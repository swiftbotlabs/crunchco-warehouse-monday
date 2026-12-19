/// Turns damp spells into SCO issues (SC.Data.Issue), one per spell, so they show up in SCO
/// Issue Management next to the KPI issues. A spell that disappears from the forecast before
/// it starts is closed as noLongerValid; a spell already under way or past stays open until
/// someone closes it (after checking the dock).
Class CrunchCo.Humidity.Issues
{

Parameter CATEGORY = "Humidity";

Parameter TRIGGERTYPE = "externalEvent";

Parameter TRIGGER = "CrunchCo Humidity Process";

/// spellsJson: output of CrunchCo.Humidity.Analyzer.FindSpells.
/// nowTs: ODBC timestamp of the batch (fetch) time; in demo mode that is the demo clock. SCO sets
/// recordCreatedTime / lastUpdatedTime itself (real time), so the batch times go in issueData
/// (raisedAt, updatedAt) and closeTime, which carry demo dates in demo mode.
/// Open humidity issues from the other weather world (demo vs live) are closed as noLongerValid.
/// Returns {"created":n,"updated":n,"closed":n}.
ClassMethod Sync(locationId As %String, spellsJson As %String, nowTs As %String, source As %String) As %DynamicObject
{
    set result = {"created":0, "updated":0, "closed":0, "handled":0}
    set spells = [].%FromJSON(spellsJson)
    set seen = ""
    set iter = spells.%GetIterator()
    while iter.%GetNext(, .spell) {
        // a person closed this spell's issue (e.g. from "Do this first"): it is handled, don't raise it again
        if ..FindHandledOverlapping(locationId, spell.start, spell.end, source) '= "" {
            set result.handled = result.handled + 1
            continue
        }
        set issue = ..FindOpenOverlapping(locationId, spell.start, spell.end, source)
        if '$isobject(issue) {
            set uid = "HUM-"_locationId_"-"_$select(##class(CrunchCo.Config).WeatherWorld(source) = "demo": "DEMO-", 1: "")_$translate(spell.start, "-: ", "")
            // the same spell was closed earlier (e.g. dropped from one forecast, back in the next)
            set issue = ##class(SC.Data.Issue).uidIndexOpen(uid)
            if '$isobject(issue) { set issue = ##class(SC.Data.Issue).%New(), issue.uid = uid }
            set issue.status = "open", issue.resolutionType = "", issue.resolutionNote = "", issue.closeTime = ""
            set issue.triggerType = ..#TRIGGERTYPE
            set issue.triggerObjectId = ..#TRIGGER
            set issue.impactedObjectType = "Location"
            set issue.impactedObjectId = locationId
            set issue.issueCategory = ..#CATEGORY
            set raisedAt = nowTs
            set result.created = result.created + 1
        } else {
            set result.updated = result.updated + 1
            set raisedAt = ""
            try { set raisedAt = {}.%FromJSON(issue.issueData).raisedAt } catch {}
            set:raisedAt="" raisedAt = nowTs
        }
        set issue.severity = spell.severity
        // urgency: 3 = starts within 12 h (or already started), 2 = within 36 h, 1 = later
        set hoursAway = ##class(CrunchCo.Humidity.Issues).HoursBetween(nowTs, spell.start)
        set issue.urgency = $select(hoursAway < 12: 3, hoursAway < 36: 2, 1: 1)
        set issue.description = $extract($select(source = "demo": "[Demo replay] ", 1: "")_"Damp air at dock: est. "_spell.peakDockRH_"% RH, "_..Short(spell.start)_" to "_..Short(spell.end)_" ("_spell.hours_" h)", 1, 128)
        set data = {"start":(spell.start), "end":(spell.end), "hours":(spell.hours), "peakDockRH":(spell.peakDockRH), "maxDewPointC":(spell.maxDewPointC), "thresholdRH":(+##class(CrunchCo.Config).Get("humidityThreshold")), "dockTempC":(+##class(CrunchCo.Config).Get("dockTempC")), "source":(source), "raisedAt":(raisedAt), "updatedAt":(nowTs)}
        set issue.issueData = data.%ToJSON()
        set issue.source = "Open-Meteo"
        set sc = issue.%Save()
        if $$$ISERR(sc) throw ##class(%Exception.StatusException).CreateFromStatus(sc)
        set seen = seen_$listbuild(issue.uid)
    }
    // close open humidity issues for spells that have not started and are no longer forecast,
    // and every open one from the other weather world (after a demo <-> live switch)
    set world = ##class(CrunchCo.Config).WeatherWorld(source)
    set rs = ##class(%SQL.Statement).%ExecDirect(, "SELECT uid, issueData FROM SC_Data.Issue WHERE issueCategory = ? AND impactedObjectId = ? AND status = 'open'", ..#CATEGORY, locationId)
    while rs.%Next() {
        continue:$listfind(seen, rs.uid)
        set d = {}.%FromJSON(rs.issueData)
        set otherWorld = (##class(CrunchCo.Config).WeatherWorld(d.source) '= world)
        if otherWorld || (d.start ] nowTs) {
            set issue = ##class(SC.Data.Issue).uidIndexOpen(rs.uid)
            continue:'$isobject(issue)
            set issue.status = "closed", issue.resolutionType = "noLongerValid"
            set issue.resolutionNote = $select(otherWorld: "Weather mode switched to "_world, 1: "Damp spell no longer in the forecast")
            set issue.closeTime = $select(otherWorld: $zdatetime($horolog, 3), 1: nowTs)
            do issue.%Save()
            set result.closed = result.closed + 1
        }
    }
    quit result
}

/// An open humidity issue for this location, from the same weather world as source, whose spell overlaps [start, end].
ClassMethod FindOpenOverlapping(locationId As %String, start As %String, end As %String, source As %String = "") As SC.Data.Issue
{
    set world = ##class(CrunchCo.Config).WeatherWorld(source), found = 0
    set rs = ##class(%SQL.Statement).%ExecDirect(, "SELECT uid, issueData FROM SC_Data.Issue WHERE issueCategory = ? AND impactedObjectId = ? AND status = 'open'", ..#CATEGORY, locationId)
    while rs.%Next() {
        set d = {}.%FromJSON(rs.issueData)
        continue:(##class(CrunchCo.Config).WeatherWorld(d.source) '= world)
        // overlap: existing.start <= end and existing.end >= start
        if ('(d.start ] end)) && ('(start ] d.end)) set found = 1 quit
    }
    quit:'found ""
    quit ##class(SC.Data.Issue).uidIndexOpen(rs.uid)
}

/// uid of a humidity issue for this location and weather world, overlapping [start, end], that a person
/// closed (resolutionType "manual", as SCO's CloseIssue API sets it); "" when there is none.
/// Issues our sync closed itself are "noLongerValid" and may be reopened when the spell comes back.
ClassMethod FindHandledOverlapping(locationId As %String, start As %String, end As %String, source As %String = "") As %String
{
    set world = ##class(CrunchCo.Config).WeatherWorld(source), found = ""
    set rs = ##class(%SQL.Statement).%ExecDirect(, "SELECT uid, issueData FROM SC_Data.Issue WHERE issueCategory = ? AND impactedObjectId = ? AND status = 'closed' AND resolutionType = 'manual'", ..#CATEGORY, locationId)
    while rs.%Next() {
        set d = {}
        try { set d = {}.%FromJSON(rs.issueData) } catch { continue }
        continue:(##class(CrunchCo.Config).WeatherWorld(d.source) '= world)
        if ('(d.start ] end)) && ('(start ] d.end)) set found = rs.uid quit
    }
    quit found
}

/// Hours from ts1 to ts2 (ODBC timestamps); negative when ts2 is earlier.
ClassMethod HoursBetween(ts1 As %String, ts2 As %String) As %Integer
{
    set h1 = $zdatetimeh(ts1, 3), h2 = $zdatetimeh(ts2, 3)
    quit ((+h2 - +h1) * 86400 + ($piece(h2, ",", 2) - $piece(h1, ",", 2))) \ 3600
}

/// "2026-12-07 02:00:00" -> "Mon Dec 7 02:00"
ClassMethod Short(ts As %String) As %String
{
    set h = $zdateh($extract(ts, 1, 10), 3), d = $zdate(h, 7)
    quit $zdate(h, 11)_" "_$piece(d, " ", 1)_" "_(+$piece(d, " ", 2))_" "_$extract(ts, 12, 16)
}

}
