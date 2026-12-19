/// Humidity alerting: dew point -> dock RH, parsing an Open-Meteo payload, damp-spell detection
/// and the SCO issue life cycle. Uses its own location id (ZTEST-LOC) and hours in 2030, so it
/// never touches the warehouse's real readings or issues.
Class CrunchCo.Tests.Humidity Extends %UnitTest.TestCase
{

Parameter LOC = "ZTEST-LOC";

Method OnBeforeAllTests() As %Status
{
    do ..Cleanup()
    quit $$$OK
}

/// every test starts from an empty test location
Method OnBeforeOneTest(testname As %String) As %Status
{
    do ..Cleanup()
    quit $$$OK
}

Method OnAfterAllTests() As %Status
{
    do ..Cleanup()
    quit $$$OK
}

ClassMethod Cleanup()
{
    set loc = ..#LOC
    &sql(DELETE FROM CrunchCo_Data.HumidityReading WHERE locationId = :loc)
    &sql(DELETE FROM SC_Data.Issue WHERE uid %STARTSWITH 'HUM-ZTEST-LOC-')
}

/// 10 hours on 2030-01-01; at a 13 C dock: dew 5 -> ~58%, 9 -> ~77%, 11 -> ~88%, 13 -> 100%.
/// Expected spells at 65%: 01:00-02:00 (2 h, peak 77) and 04:00-07:00 (4 h, peak 100).
ClassMethod Payload() As %String
{
    set h = {"time":[], "temperature_2m":[], "relative_humidity_2m":[], "dew_point_2m":[], "precipitation":[]}
    set dews = $lb(5, 9, 9, 5, 11, 11, 13, 11, 5, 5)
    for i=1:1:$ll(dews) {
        do h.time.%Push("2030-01-01T"_$translate($justify(i-1, 2), " ", "0")_":00")
        do h."temperature_2m".%Push(2), h."relative_humidity_2m".%Push(90), h."dew_point_2m".%Push($li(dews, i)), h.precipitation.%Push(0)
    }
    quit {"latitude":40.27, "longitude":-76.88, "hourly":(h)}.%ToJSON()
}

Method TestDockRH()
{
    set a = "CrunchCo.Humidity.Analyzer"
    do $$$AssertEquals($classmethod(a, "DockRH", 13, 13), 100, "dew point = dock temp -> 100%")
    do $$$AssertEquals($classmethod(a, "DockRH", 20, 13), 100, "capped at 100%")
    set v = $classmethod(a, "DockRH", 5, 13)
    do $$$AssertTrue((v > 56) && (v < 60), "dew 5 C at a 13 C dock is about 58%: "_v)
    set v = $classmethod(a, "DockRH", -5, 13)
    do $$$AssertTrue((v > 25) && (v < 30), "dry cold air (dew -5 C) is about 28%: "_v)
}

Method TestStoreAndFindSpells()
{
    set out = {}.%FromJSON(##class(CrunchCo.Humidity.Analyzer).StorePayload(..Payload(), ..#LOC, "recorded", "2030-01-01T00:00", 13))
    do $$$AssertEquals(out.stored, 10, "10 hourly rows stored")
    do $$$AssertEquals(out.forecastHours, 9, "9 hours after the fetch time are forecast")
    // storing the same payload again updates rows instead of duplicating them
    do ##class(CrunchCo.Humidity.Analyzer).StorePayload(..Payload(), ..#LOC, "recorded", "2030-01-01T00:00", 13)
    set loc = ..#LOC
    &sql(SELECT COUNT(*) INTO :n FROM CrunchCo_Data.HumidityReading WHERE locationId = :loc)
    do $$$AssertEquals(n, 10, "idempotent upsert")

    set spells = [].%FromJSON(##class(CrunchCo.Humidity.Analyzer).FindSpells(..#LOC, "2030-01-01 00:00:00", 65, 80, 3))
    do $$$AssertEquals(spells.%Size(), 1, "one spell of 3 h or more")
    set s = spells.%Get(0)
    do $$$AssertEquals(s.start, "2030-01-01 04:00:00", "spell start")
    do $$$AssertEquals(s.end, "2030-01-01 07:00:00", "spell end")
    do $$$AssertEquals(s.hours, 4, "spell length")
    do $$$AssertEquals(s.peakDockRH, 100, "spell peak")
    do $$$AssertEquals(s.severity, 3, "peak >= 80% is severe")
    // positive control: the 2-hour spell exists in the data and is only left out by the 3-hour rule
    set spells = [].%FromJSON(##class(CrunchCo.Humidity.Analyzer).FindSpells(..#LOC, "2030-01-01 00:00:00", 65, 80, 2))
    do $$$AssertEquals(spells.%Size(), 2, "with minHours=2 the short spell appears too")
    do:spells.%Size()=2 $$$AssertEquals(spells.%Get(0).severity, 2, "short spell peaks at ~77%: not severe")
    // and a threshold above every reading finds nothing
    set spells = [].%FromJSON(##class(CrunchCo.Humidity.Analyzer).FindSpells(..#LOC, "2030-01-01 00:00:00", 101, 101, 1))
    do $$$AssertEquals(spells.%Size(), 0, "threshold above 100% -> no spells")
}

Method TestRejectsBadPayloads()
{
    set a = "CrunchCo.Humidity.Analyzer"
    do $$$AssertTrue(..Raises(a, "StorePayload", ..Payload(), ..#LOC, "recorded", "2030-01-01T00:00", 13, 100), "payload over the size cap")
    do $$$AssertTrue(..Raises(a, "StorePayload", ..Payload(), ..#LOC, "evil", "2030-01-01T00:00", 13), "unknown source")
    do $$$AssertTrue(..Raises(a, "StorePayload", "{""hourly"":{}}", ..#LOC, "live", "2030-01-01T00:00", 13), "no hourly.time")
    do $$$AssertTrue(..Raises(a, "StorePayload", "not json", ..#LOC, "live", "2030-01-01T00:00", 13), "not JSON")
    do $$$AssertTrue(..Raises(a, "StorePayload", ..Payload(), ..#LOC, "live", "yesterday", 13), "bad fetchedAt")
    // control: the same call with good arguments does not raise
    do $$$AssertNotTrue(..Raises(a, "StorePayload", ..Payload(), ..#LOC, "recorded", "2030-01-01T00:00", 13), "good payload accepted")
}

/// Demo replay and live weather are two separate worlds: readings are kept apart, a demo issue
/// carries the demo clock in issueData, and switching worlds closes the other world's open issues.
Method TestDemoAndLiveWorlds()
{
    set a = "CrunchCo.Humidity.Analyzer"
    do $classmethod(a, "StorePayload", ..Payload(), ..#LOC, "demo", "2030-01-01T00:00", 13)
    do $classmethod(a, "StorePayload", ..Payload(), ..#LOC, "live", "2030-01-01T00:00", 13)
    set loc = ..#LOC
    &sql(SELECT COUNT(*) INTO :n FROM CrunchCo_Data.HumidityReading WHERE locationId = :loc AND source IN ('demo', 'live'))
    do $$$AssertEquals(n, 20, "same hours from two sources are stored side by side")
    set spells = [].%FromJSON($classmethod(a, "FindSpells", ..#LOC, "2030-01-01 00:00:00", 65, 80, 3, "demo"))
    do $$$AssertEquals(spells.%Size(), 1, "demo spells")
    do:spells.%Size() $$$AssertEquals(spells.%Get(0).hours, 4, "a spell is not doubled by the other source")
    set spells = [].%FromJSON($classmethod(a, "FindSpells", ..#LOC, "2030-01-01 00:00:00", 65, 80, 3, ""))
    do $$$AssertEquals(spells.%Size(), 1, "duplicate hours do not stretch the 2-hour spell past the 3-hour rule")
    do:spells.%Size() $$$AssertEquals(spells.%Get(0).hours, 4, "duplicate hours are counted once even without a source filter")

    set spells = $classmethod(a, "FindSpells", ..#LOC, "2030-01-01 00:00:00", 65, 80, 3, "demo")
    set r = ##class(CrunchCo.Humidity.Issues).Sync(..#LOC, spells, "2030-01-01 00:00:00", "demo")
    do $$$AssertEquals(r.created, 1, "demo issue created")
    set issue = ##class(SC.Data.Issue).uidIndexOpen("HUM-"_..#LOC_"-DEMO-20300101040000")
    do $$$AssertTrue($isobject(issue), "demo issue has a DEMO uid")
    quit:'$isobject(issue)
    do $$$AssertEquals({}.%FromJSON(issue.issueData).raisedAt, "2030-01-01 00:00:00", "raisedAt is the demo clock")
    do $$$AssertTrue(issue.description [ "[Demo replay]", "description says it is a demo replay")
    // a live sync with the same spell does not reuse the demo issue
    set live = $classmethod(a, "FindSpells", ..#LOC, "2030-01-01 00:00:00", 65, 80, 3, "live")
    set r = ##class(CrunchCo.Humidity.Issues).Sync(..#LOC, live, "2030-01-01 00:00:00", "live")
    do $$$AssertEquals(r.created, 1, "live world gets its own issue")
    do $$$AssertEquals(r.closed, 1, "the demo issue is closed by the switch to live")
    set issue = ##class(SC.Data.Issue).uidIndexOpen("HUM-"_..#LOC_"-DEMO-20300101040000")
    do $$$AssertEquals(issue.status, "closed", "demo issue closed")
    do $$$AssertEquals(issue.resolutionNote, "Weather mode switched to live", "resolution note")
}

ClassMethod Raises(cls, method, args...) As %Boolean
{
    set raised = 0
    try { do $classmethod(cls, method, args...) } catch { set raised = 1 }
    quit raised
}

/// SCO issue life cycle: create, update (no duplicate), close when a future spell leaves the
/// forecast, but keep it open once the spell has started.
Method TestIssueLifeCycle()
{
    do ##class(CrunchCo.Humidity.Analyzer).StorePayload(..Payload(), ..#LOC, "recorded", "2030-01-01T00:00", 13)
    set spells = ##class(CrunchCo.Humidity.Analyzer).FindSpells(..#LOC, "2030-01-01 00:00:00", 65, 80, 3)
    set uid = "HUM-"_..#LOC_"-20300101040000"

    set r = ##class(CrunchCo.Humidity.Issues).Sync(..#LOC, spells, "2030-01-01 00:00:00", "recorded")
    do $$$AssertEquals(r.created, 1, "one issue created")
    set issue = ##class(SC.Data.Issue).uidIndexOpen(uid)
    do $$$AssertTrue($isobject(issue), "issue "_uid_" exists")
    quit:'$isobject(issue)
    do $$$AssertEquals(issue.status, "open", "open")
    do $$$AssertEquals(issue.issueCategory, "Humidity", "category")
    do $$$AssertEquals(issue.triggerType, "externalEvent", "trigger type")
    do $$$AssertEquals(issue.severity, 3, "severe")
    do $$$AssertEquals(issue.urgency, 3, "starts within 12 h -> urgent")
    do $$$AssertTrue($length(issue.description) <= 128, "description fits SCO's 128 chars")
    do $$$AssertEquals({}.%FromJSON(issue.issueData).thresholdRH, 65, "threshold recorded in issueData")

    set r = ##class(CrunchCo.Humidity.Issues).Sync(..#LOC, spells, "2030-01-01 01:00:00", "recorded")
    do $$$AssertEquals(r.created, 0, "second run creates nothing")
    do $$$AssertEquals(r.updated, 1, "second run updates the issue")
    &sql(SELECT COUNT(*) INTO :n FROM SC_Data.Issue WHERE uid %STARTSWITH 'HUM-ZTEST-LOC-')
    do $$$AssertEquals(n, 1, "still one issue")

    set r = ##class(CrunchCo.Humidity.Issues).Sync(..#LOC, "[]", "2030-01-01 02:00:00", "recorded")
    do $$$AssertEquals(r.closed, 1, "spell gone from the forecast before it started -> closed")
    set issue = ##class(SC.Data.Issue).uidIndexOpen(uid)
    do $$$AssertEquals(issue.status, "closed", "closed")
    do $$$AssertEquals(issue.resolutionType, "noLongerValid", "resolution")

    set r = ##class(CrunchCo.Humidity.Issues).Sync(..#LOC, spells, "2030-01-01 03:00:00", "recorded")
    do $$$AssertEquals(r.created, 1, "spell back in the forecast -> reopened")
    set issue = ##class(SC.Data.Issue).uidIndexOpen(uid)
    do $$$AssertEquals(issue.status, "open", "reopened")
    set r = ##class(CrunchCo.Humidity.Issues).Sync(..#LOC, "[]", "2030-01-01 05:00:00", "recorded")
    do $$$AssertEquals(r.closed, 0, "a spell that has started is not auto-closed")
    set issue = ##class(SC.Data.Issue).uidIndexOpen(uid)
    do $$$AssertEquals(issue.status, "open", "left open for someone to check the dock")
}

/// A spell's issue closed by a person (here through the dashboard's write-back, i.e. SCO's CloseIssue)
/// stays closed on the next refresh; one our sync closed itself as noLongerValid is reopened (see
/// TestIssueLifeCycle), so the difference is the resolution type.
Method TestManualCloseIsRespected()
{
    do ##class(CrunchCo.Humidity.Analyzer).StorePayload(..Payload(), ..#LOC, "recorded", "2030-01-01T00:00", 13)
    set spells = ##class(CrunchCo.Humidity.Analyzer).FindSpells(..#LOC, "2030-01-01 00:00:00", 65, 80, 3)
    set uid = "HUM-"_..#LOC_"-20300101040000"
    set r = ##class(CrunchCo.Humidity.Issues).Sync(..#LOC, spells, "2030-01-01 00:00:00", "recorded")
    do $$$AssertEquals(r.created, 1, "issue raised")
    set out = ##class(CrunchCo.API.Actions).CloseIssue({"issueId":(uid), "note":"Doors shut, goods moved"})
    do $$$AssertEquals(out.result, "closed", "closed from the dashboard")
    set r = ##class(CrunchCo.Humidity.Issues).Sync(..#LOC, spells, "2030-01-01 01:00:00", "recorded")
    do $$$AssertEquals(r.created, 0, "the next refresh does not raise it again")
    do $$$AssertEquals(r.handled, 1, "it counts the spell as handled")
    set issue = ##class(SC.Data.Issue).uidIndexOpen(uid)
    do $$$AssertEquals(issue.status, "closed", "still closed")
    do $$$AssertEquals(issue.resolutionType, "manual", "still the person's resolution")
}

}
