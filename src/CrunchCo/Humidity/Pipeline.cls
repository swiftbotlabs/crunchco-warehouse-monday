/// The humidity ingest steps, callable from the production, the REST API and the unit tests.
Class CrunchCo.Humidity.Pipeline
{

/// Warehouse coordinates from SC_Data.Location ("lat, lon" in the coordinates column).
ClassMethod WarehouseLatLon(Output lat As %String, Output lon As %String) As %Status
{
    set wh = ##class(CrunchCo.Config).Get("warehouse")
    &sql(SELECT latitude, longitude, coordinates INTO :lat, :lon, :co FROM SC_Data.Location WHERE uid = :wh)
    if SQLCODE '= 0 quit $$$ERROR($$$GeneralError, "Warehouse location "_wh_" not found")
    if (lat = "") && (co [ ",") set lat = $zstrip($piece(co, ",", 1), "<>W"), lon = $zstrip($piece(co, ",", 2), "<>W")
    if '$match(lat, "-?\d{1,3}(\.\d+)?") || '$match(lon, "-?\d{1,3}(\.\d+)?") quit $$$ERROR($$$GeneralError, "Bad warehouse coordinates")
    quit $$$OK
}

/// Read the recorded Open-Meteo file (configured in CrunchCo.Config WEATHERFILE).
ClassMethod ReadRecorded(Output payload As %String, Output fetchedAt As %String) As %Status
{
    quit ..ReadFile(##class(CrunchCo.Config).Get("weatherFile"), .payload, .fetchedAt)
}

/// Read the demo replay file; the "fetch time" is the demo clock (CrunchCo.Config DEMOCLOCK).
ClassMethod ReadDemo(Output payload As %String, Output fetchedAt As %String) As %Status
{
    set sc = ..ReadFile(##class(CrunchCo.Config).Get("demoWeatherFile"), .payload, .fetchedAt)
    quit:$$$ISERR(sc) sc
    set fetchedAt = ##class(CrunchCo.Config).Get("demoClock")
    if '$match(fetchedAt, "\d{4}-\d{2}-\d{2}T\d{2}:\d{2}") quit $$$ERROR($$$GeneralError, "demoClock must look like 2026-12-11T07:00")
    quit $$$OK
}

/// A wrapped Open-Meteo response: {"recordedAt":..., "response":{...}}.
ClassMethod ReadFile(file As %String, Output payload As %String, Output fetchedAt As %String) As %Status
{
    set payload = "", fetchedAt = ""
    if '##class(%File).Exists(file) quit $$$ERROR($$$GeneralError, "Recorded weather file not found: "_file)
    if ##class(%File).GetFileSize(file) > 2000000 quit $$$ERROR($$$GeneralError, "Recorded weather file too large")
    set stream = ##class(%Stream.FileCharacter).%New()
    set sc = stream.LinkToFile(file)
    quit:$$$ISERR(sc) sc
    try {
        set wrap = {}.%FromJSON(stream)
        set payload = wrap.response.%ToJSON(), fetchedAt = wrap.recordedAt
    } catch ex {
        quit
    }
    quit:$data(ex) ex.AsStatus()
    quit $$$OK
}

/// Store readings, find damp spells from 6 h before fetch time onward, sync SCO issues, rebuild the cube.
ClassMethod Ingest(payload As %String, source As %String, fetchedAt As %String) As %DynamicObject
{
    set wh = ##class(CrunchCo.Config).Get("warehouse")
    set stored = {}.%FromJSON(##class(CrunchCo.Humidity.Analyzer).StorePayload(payload, wh, source, fetchedAt, +##class(CrunchCo.Config).Get("dockTempC")))
    set ^CrunchCo.Humidity("lastFetch") = $listbuild(fetchedAt, source, $zdatetime($ztimestamp, 3) _ "Z")
    set nowTs = $translate(fetchedAt, "T", " ")_":00"
    set h = $zdatetimeh(nowTs, 3), fromTs = $zdatetime(($piece(h, ",") - ($piece(h, ",", 2) < 21600))_","_(($piece(h, ",", 2) - 21600) # 86400), 3)
    set spells = ##class(CrunchCo.Humidity.Analyzer).FindSpells(wh, fromTs, +##class(CrunchCo.Config).Get("humidityThreshold"), +##class(CrunchCo.Config).Get("humiditySevere"), +##class(CrunchCo.Config).Get("humidityMinHours"), source)
    set issues = ##class(CrunchCo.Humidity.Issues).Sync(wh, spells, nowTs, source)
    set sc = ##class(%DeepSee.Utils).%BuildCube("CrunchCoHumidity", 0, 0)
    quit {"source":(source), "fetchedAt":(fetchedAt), "stored":(stored), "spells":([].%FromJSON(spells)), "issues":(issues), "cubeBuilt":($$$ISOK(sc))}
}

/// Run one ingest outside the production (used by the REST API, setup and tests).
/// source "auto" follows the weather mode; "live" tries Open-Meteo directly and falls back to
/// the recorded file; "demo" replays the demo file at the demo clock.
ClassMethod RunOnce(source As %String = "auto") As %DynamicObject
{
    if (source = "auto") || (source = "") set source = ##class(CrunchCo.Config).WeatherMode()
    set payload = "", fetchedAt = "", used = source
    if source = "demo" {
        set sc = ..ReadDemo(.payload, .fetchedAt)
        if $$$ISERR(sc) throw ##class(%Exception.StatusException).CreateFromStatus(sc)
    }
    if source = "live" {
        set sc = ..FetchLive(.payload, .fetchedAt)
        if $$$ISERR(sc) set used = "recorded"
    }
    if used = "recorded" {
        set sc = ..ReadRecorded(.payload, .fetchedAt)
        if $$$ISERR(sc) throw ##class(%Exception.StatusException).CreateFromStatus(sc)
    }
    set r = ..Ingest(payload, used, fetchedAt)
    if source '= used set r.fallback = "Open-Meteo unavailable, used the recorded file"
    quit r
}

/// Direct Open-Meteo call (same request as the business operation), for RunOnce.
ClassMethod FetchLive(Output payload As %String, Output fetchedAt As %String) As %Status
{
    set sc = ..WarehouseLatLon(.lat, .lon)
    quit:$$$ISERR(sc) sc
    set http = ##class(%Net.HttpRequest).%New()
    set http.Server = "api.open-meteo.com", http.Https = 1, http.SSLConfiguration = "CrunchCoTLS", http.Timeout = 15
    try {
        set sc = http.Get("/v1/forecast?latitude="_lat_"&longitude="_lon_"&hourly=relative_humidity_2m,temperature_2m,dew_point_2m,precipitation&past_days=1&forecast_days=3&timezone=America%2FNew_York")
    } catch ex { set sc = ex.AsStatus() }
    quit:$$$ISERR(sc) sc
    if http.HttpResponse.StatusCode '= 200 quit $$$ERROR($$$GeneralError, "Open-Meteo HTTP "_http.HttpResponse.StatusCode)
    if http.HttpResponse.Data.Size > 1000000 quit $$$ERROR($$$GeneralError, "Open-Meteo response too large")
    set payload = http.HttpResponse.Data.Read(1000000)
    try { set obj = {}.%FromJSON(payload) } catch { set obj = "" }
    if '$isobject(obj) || '$isobject(obj.hourly) quit $$$ERROR($$$GeneralError, "Open-Meteo response is not the expected JSON")
    set utc = $ztimestamp, secs = $piece(utc, ",", 1) * 86400 + $piece(utc, ",", 2) + obj."utc_offset_seconds"
    set fetchedAt = $translate($extract($zdatetime((secs \ 86400)_","_(secs # 86400), 3), 1, 16), " ", "T")
    quit $$$OK
}

/// Refresh on request (REST API): through the production's humidity service when the
/// production is running (so the run shows up in the message trace), otherwise in-process.
ClassMethod Refresh(source As %String = "auto") As %DynamicObject
{
    set running = 0
    try { set running = ##class(Ens.Director).IsProductionRunning() } catch {}
    if running {
        set sc = ##class(Ens.Director).CreateBusinessService("CrunchCo Humidity Service", .svc)
        if $$$ISOK(sc) {
            set req = ##class(CrunchCo.Humidity.FetchRequest).%New(), req.Source = source
            set sc = svc.ProcessInput(req, .resp)
            if $$$ISOK(sc) && $isobject($get(resp)) {
                set r = {}.%FromJSON(resp.StringValue), r.via = "production"
                quit r
            }
        }
    }
    set r = ..RunOnce(source), r.via = "direct"
    quit r
}

}
