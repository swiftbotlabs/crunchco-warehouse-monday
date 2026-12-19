/// REST API of the CrunchCo Monday Morning app, web application /crunchco/api (password login).
Class CrunchCo.API.Dispatch Extends %CSP.REST
{

Parameter CONTENTTYPE = "application/json";

Parameter CHARSET = "utf-8";

Parameter HandleCorsRequest = 0;

XData UrlMap [ XMLNamespace = "http://www.intersystems.com/urlmap" ]
{
<Routes>
  <Route Url="/health" Method="GET" Call="Health"/>
  <Route Url="/lots/next" Method="GET" Call="NextLotQuery"/>
  <Route Url="/lots/next/:item" Method="GET" Call="NextLot"/>
  <Route Url="/lots/:item" Method="GET" Call="AllLots"/>
  <Route Url="/monday" Method="GET" Call="Monday"/>
  <Route Url="/outlook" Method="GET" Call="Outlook"/>
  <Route Url="/humidity/refresh" Method="POST" Call="RefreshHumidity"/>
  <Route Url="/actions/close-issue" Method="POST" Call="ActionCloseIssue"/>
  <Route Url="/actions/draft-po" Method="POST" Call="ActionDraftPO"/>
  <Route Url="/actions/log" Method="GET" Call="ActionLog"/>
</Routes>
}

/// Liveness plus data counts: {status, asOf, counts}
ClassMethod Health() As %Status
{
    quit ..Run("Health")
}

ClassMethod NextLotQuery() As %Status
{
    quit ..Run("NextLot", $get(%request.Data("item", 1)))
}

ClassMethod NextLot(item As %String) As %Status
{
    quit ..Run("NextLot", item)
}

ClassMethod AllLots(item As %String) As %Status
{
    quit ..Run("AllLots", item)
}

ClassMethod Monday() As %Status
{
    quit ..Run("Monday")
}

ClassMethod Outlook() As %Status
{
    quit ..Run("Outlook")
}

ClassMethod RefreshHumidity() As %Status
{
    quit ..Run("RefreshHumidity")
}

/// Write-back: close an SCO issue with a resolution note. Body {"issueId", "note"}.
ClassMethod ActionCloseIssue() As %Status
{
    quit ..Run("ActionCloseIssue")
}

/// Write-back: draft purchase order for a part below minimum stock. Body {"item"}.
ClassMethod ActionDraftPO() As %Status
{
    quit ..Run("ActionDraftPO")
}

/// The write-back audit trail, newest first.
ClassMethod ActionLog() As %Status
{
    quit ..Run("ActionLog")
}

/// Checks a write-back request before anything changes, and returns its JSON body:
///  - the user holds the CrunchCo_Actions resource (403 FORBIDDEN)
///  - same origin: an Origin header, when the browser sends one, must be this host; Sec-Fetch-Site must
///    be same-origin or none (403 CROSS_ORIGIN). With the JSON content type below, a cross-site page
///    cannot send this request without a CORS preflight, which this API never grants.
///  - Content-Type application/json (415 UNSUPPORTED_MEDIA_TYPE), body at most 4 KB (413), a JSON object (400 BAD_JSON)
///  - at most 20 write-backs per user per minute (429 RATE_LIMITED)
ClassMethod Guard(Output raw As %String) As %DynamicObject
{
    set raw = ""
    if '$system.Security.Check(##class(CrunchCo.API.Actions).#RESOURCE, "USE") {
        do ##class(CrunchCo.API.Error).Throw("403 Forbidden", "FORBIDDEN", "Your account may read but not change SCO data here. It needs the role "_##class(CrunchCo.API.Actions).#ROLE_".")
    }
    set origin = %request.GetCgiEnv("HTTP_ORIGIN"), host = %request.GetCgiEnv("HTTP_HOST"), site = $zconvert(%request.GetCgiEnv("HTTP_SEC_FETCH_SITE"), "L")
    if (origin '= "") && ($piece(origin, "://", 2, *) '= host) do ##class(CrunchCo.API.Error).Throw("403 Forbidden", "CROSS_ORIGIN", "Write-back requests must come from this site.")
    if (site '= "") && (site '= "same-origin") && (site '= "none") do ##class(CrunchCo.API.Error).Throw("403 Forbidden", "CROSS_ORIGIN", "Write-back requests must come from this site.")
    if $zconvert($piece(%request.ContentType, ";"), "L") '= "application/json" do ##class(CrunchCo.API.Error).Throw("415 Unsupported Media Type", "UNSUPPORTED_MEDIA_TYPE", "Send the body as application/json.")
    set content = %request.Content
    if '$isobject(content) do ##class(CrunchCo.API.Error).Throw("400 Bad Request", "BAD_JSON", "The body must be a JSON object.")
    if content.Size > 4096 do ##class(CrunchCo.API.Error).Throw("413 Payload Too Large", "TOO_LARGE", "The body is limited to 4 KB.")
    do content.Rewind()
    set raw = content.Read(4097)
    set body = ""
    try { set body = {}.%FromJSON(raw) } catch {}
    if '$isobject(body) || 'body.%IsA("%DynamicObject") do ##class(CrunchCo.API.Error).Throw("400 Bad Request", "BAD_JSON", "The body must be a JSON object.")
    // rate limit per user: 20 per rolling minute (counted per minute slot)
    set slot = $zdatetime($ztimestamp, 3, , 0), slot = $extract(slot, 1, 16)
    set n = $increment(^CrunchCo.ActionRate($username, slot))
    kill:$order(^CrunchCo.ActionRate($username, ""))'=slot ^CrunchCo.ActionRate($username, $order(^CrunchCo.ActionRate($username, "")))
    if n > 20 do ##class(CrunchCo.API.Error).Throw("429 Too Many Requests", "RATE_LIMITED", "Too many changes in one minute.")
    quit body
}

/// Runs one handler, turning CrunchCo.API.Error into a JSON error with its HTTP status and any
/// other exception into a 500 that does not leak internals.
ClassMethod Run(what As %String, arg As %String = "") As %Status [ Private ]
{
    try {
        // the read-only login for external BI tools (CrunchCo.Setup.Installer.BIReader) may SELECT the BI views over SQL
        // and nothing else: refuse it here rather than answer with half a dashboard
        set r = $listfromstring($roles), r = $select($listfind(r, "CrunchCoBIReader"): $listlength(r) = 1, 1: 0)
        if r do ##class(CrunchCo.API.Error).Throw("403 Forbidden", "BI_READER_ONLY", "This login is for external BI tools over SQL only.")
        set asOf = $get(%request.Data("asOf", 1)), minDays = $get(%request.Data("minDays", 1))
        if $length(asOf) > 20 || ($length(minDays) > 5) do ##class(CrunchCo.API.Error).Throw("400 Bad Request", "BAD_PARAM", "Parameter too long.")
        if what = "Health" {
            &sql(SELECT COUNT(*) INTO :inv FROM SC_Data.ProductInventory)
            &sql(SELECT COUNT(*) INTO :po FROM SC_Data.PurchaseOrder)
            set out = {"status":"ok", "asOf":(##class(CrunchCo.Config).AsOf()), "counts":{"inventoryLots":(+inv), "purchaseOrders":(+po)}, "humidityLastFetch":($listget($get(^CrunchCo.Humidity("lastFetch")), 1))}
        } elseif what = "NextLot" {
            set out = ##class(CrunchCo.API.Lots).NextLot(arg, asOf, minDays)
        } elseif what = "AllLots" {
            set out = ##class(CrunchCo.API.Lots).AllLots(arg, asOf, minDays)
        } elseif what = "Monday" {
            set out = ##class(CrunchCo.API.Monday).Build()
        } elseif what = "Outlook" {
            set out = ##class(CrunchCo.API.Outlook).Build()
        } elseif what = "ActionCloseIssue" {
            set action = "closeIssue", body = ..Guard(.raw), target = body.issueId
            set out = ##class(CrunchCo.API.Actions).CloseIssue(body)
            do ..Audit(action, target, out, 200, "", raw)
        } elseif what = "ActionDraftPO" {
            set action = "draftPurchaseOrder", body = ..Guard(.raw), target = body.item
            set out = ##class(CrunchCo.API.Actions).DraftPurchaseOrder(body)
            if out.result = "drafted" set %response.Status = "201 Created"
            do ..Audit(action, target, out, $select(out.result = "drafted": 201, 1: 200), "", raw)
        } elseif what = "ActionLog" {
            set out = {"entries":(##class(CrunchCo.API.Actions).Log(20))}
        } elseif what = "RefreshHumidity" {
            // optional ?mode=demo|live switches the weather mode first (it is stored for the hourly service too)
            set mode = $get(%request.Data("mode", 1))
            if (mode '= "") && (mode '= "demo") && (mode '= "live") do ##class(CrunchCo.API.Error).Throw("400 Bad Request", "BAD_MODE", "mode must be demo or live.")
            // at most one refresh per 30 seconds (a live refresh calls Open-Meteo)
            set last = $get(^CrunchCo.Humidity("lastRefreshRequest"))
            if (last '= "") && ($zhorolog - last < 30) && (last <= $zhorolog) do ##class(CrunchCo.API.Error).Throw("429 Too Many Requests", "RATE_LIMITED", "Humidity was refreshed less than 30 seconds ago.")
            set ^CrunchCo.Humidity("lastRefreshRequest") = $zhorolog
            if mode '= "" set ^CrunchCo.Config("weatherMode") = mode
            set source = "auto"
            set out = ##class(CrunchCo.Humidity.Pipeline).Refresh(source)
        }
        write out.%ToJSON()
    } catch ex {
        if ex.%IsA("CrunchCo.API.Error") {
            set %response.Status = ex.HttpStatus
            write ex.ToJSON().%ToJSON()
            if $get(action) = "" set action = $case(what, "ActionCloseIssue": "closeIssue", "ActionDraftPO": "draftPurchaseOrder", : "")
            if action '= "" do ..Audit(action, $get(target), "", +ex.HttpStatus, ex.ErrorCode, $get(raw))
        } else {
            set %response.Status = "500 Internal Server Error"
            if $get(action) '= "" do ..Audit(action, $get(target), "", 500, "INTERNAL", $get(raw))
            do ##class(%SYS.System).WriteToConsoleLog("CrunchCo API error: "_ex.DisplayString(), 0, 1)
            write {"error":{"code":"INTERNAL", "message":"Unexpected server error; see the IRIS messages log."}}.%ToJSON()
        }
    }
    quit $$$OK
}

/// One audit row per write-back request (also the refused ones). Never fails the request.
ClassMethod Audit(action As %String, target, out, httpStatus As %Integer, errorCode As %String = "", raw As %String = "") [ Private ]
{
    try {
        set target = $select($isobject($get(target)): "", 1: $extract($get(target), 1, 256))
        set outcome = $select(errorCode '= "": $select(httpStatus >= 500: "error", 1: "rejected"), 1: $case($select($isobject(out): out.result, 1: ""), "closed": "done", "drafted": "done", "alreadyClosed": "already", "alreadyDrafted": "already", : "done"))
        set detail = $select(errorCode '= "": errorCode, $isobject(out) && $isobject(out.purchaseOrder): out.purchaseOrder.uid_" "_out.purchaseOrder.supplier, $isobject(out) && $isobject(out.issue): out.issue.uid_" -> "_out.issue.status, 1: "")
        do ##class(CrunchCo.Data.ActionLog).Add(action, target, outcome, httpStatus, detail, $extract(raw, 1, 1200))
    } catch {}
}

}
