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
/// nowTs: ODBC timestamp of the batch (fetch) time. Returns {"created":n,"updated":n,"closed":n}.
ClassMethod Sync(locationId As %String, spellsJson As %String, nowTs As %String, source As %String) As %DynamicObject
{
    set result = {"created":0, "updated":0, "closed":0}
    set spells = [].%FromJSON(spellsJson)
    set seen = ""
    set iter = spells.%GetIterator()
    while iter.%GetNext(, .spell) {
        set issue = ..FindOpenOverlapping(locationId, spell.start, spell.end)
        if '$isobject(issue) {
            set uid = "HUM-"_locationId_"-"_$translate(spell.start, "-: ", "")
            // the same spell was closed earlier (e.g. dropped from one forecast, back in the next)
            set issue = ##class(SC.Data.Issue).uidIndexOpen(uid)
            if '$isobject(issue) { set issue = ##class(SC.Data.Issue).%New(), issue.uid = uid }
            set issue.status = "open", issue.resolutionType = "", issue.resolutionNote = "", issue.closeTime = ""
            set issue.triggerType = ..#TRIGGERTYPE
            set issue.triggerObjectId = ..#TRIGGER
            set issue.impactedObjectType = "Location"
            set issue.impactedObjectId = locationId
            set issue.issueCategory = ..#CATEGORY
            set result.created = result.created + 1
        } else {
            set result.updated = result.updated + 1
        }
        set issue.severity = spell.severity
        // urgency: 3 = starts within 12 h (or already started), 2 = within 36 h, 1 = later
        set hoursAway = ##class(CrunchCo.Humidity.Issues).HoursBetween(nowTs, spell.start)
        set issue.urgency = $select(hoursAway < 12: 3, hoursAway < 36: 2, 1: 1)
        set issue.description = $extract("Damp air at dock: est. "_spell.peakDockRH_"% RH, "_..Short(spell.start)_" to "_..Short(spell.end)_" ("_spell.hours_" h)", 1, 128)
        set data = {"start":(spell.start), "end":(spell.end), "hours":(spell.hours), "peakDockRH":(spell.peakDockRH), "maxDewPointC":(spell.maxDewPointC), "thresholdRH":(+##class(CrunchCo.Config).Get("humidityThreshold")), "dockTempC":(+##class(CrunchCo.Config).Get("dockTempC")), "source":(source)}
        set issue.issueData = data.%ToJSON()
        set issue.source = "Open-Meteo"
        set sc = issue.%Save()
        if $$$ISERR(sc) throw ##class(%Exception.StatusException).CreateFromStatus(sc)
        set seen = seen_$listbuild(issue.uid)
    }
    // close open humidity issues for spells that have not started and are no longer forecast
    set rs = ##class(%SQL.Statement).%ExecDirect(, "SELECT uid, issueData FROM SC_Data.Issue WHERE issueCategory = ? AND impactedObjectId = ? AND status = 'open'", ..#CATEGORY, locationId)
    while rs.%Next() {
        continue:$listfind(seen, rs.uid)
        set d = {}.%FromJSON(rs.issueData)
        if d.start ] nowTs {
            set issue = ##class(SC.Data.Issue).uidIndexOpen(rs.uid)
            continue:'$isobject(issue)
            set issue.status = "closed", issue.resolutionType = "noLongerValid"
            set issue.resolutionNote = "Damp spell no longer in the forecast"
            set issue.closeTime = $zdatetime($horolog, 3)
            do issue.%Save()
            set result.closed = result.closed + 1
        }
    }
    quit result
}

/// An open humidity issue for this location whose spell overlaps [start, end].
ClassMethod FindOpenOverlapping(locationId As %String, start As %String, end As %String) As SC.Data.Issue
{
    set rs = ##class(%SQL.Statement).%ExecDirect(, "SELECT uid, issueData FROM SC_Data.Issue WHERE issueCategory = ? AND impactedObjectId = ? AND status = 'open'", ..#CATEGORY, locationId)
    while rs.%Next() {
        set d = {}.%FromJSON(rs.issueData)
        // overlap (or touching within the same spell): existing.start <= end and existing.end >= start
        if ('(d.start ] end)) && ('(start ] d.end)) quit
    }
    quit:'$data(d) ""
    quit:(d.start ] end)||(start ] d.end) ""
    quit ##class(SC.Data.Issue).uidIndexOpen(rs.uid)
}

/// Hours from ts1 to ts2 (ODBC timestamps); negative when ts2 is earlier.
ClassMethod HoursBetween(ts1 As %String, ts2 As %String) As %Integer
{
    set h1 = $zdatetimeh(ts1, 3), h2 = $zdatetimeh(ts2, 3)
    quit ((+h2 - +h1) * 86400 + ($piece(h2, ",", 2) - $piece(h1, ",", 2))) \ 3600
}

/// "2026-12-07 02:00:00" -> "Dec 7 02:00"
ClassMethod Short(ts As %String) As %String
{
    set d = $zdate($zdateh($extract(ts, 1, 10), 3), 7)
    quit $piece(d, " ", 1)_" "_(+$piece(d, " ", 2))_" "_$extract(ts, 12, 16)
}

}
