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
  <Route Url="/humidity/refresh" Method="POST" Call="RefreshHumidity"/>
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

ClassMethod RefreshHumidity() As %Status
{
    quit ..Run("RefreshHumidity")
}

/// Runs one handler, turning CrunchCo.API.Error into a JSON error with its HTTP status and any
/// other exception into a 500 that does not leak internals.
ClassMethod Run(what As %String, arg As %String = "") As %Status [ Private ]
{
    try {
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
        } else {
            set %response.Status = "500 Internal Server Error"
            do ##class(%SYS.System).WriteToConsoleLog("CrunchCo API error: "_ex.DisplayString(), 0, 1)
            write {"error":{"code":"INTERNAL", "message":"Unexpected server error; see the IRIS messages log."}}.%ToJSON()
        }
    }
    quit $$$OK
}

}
