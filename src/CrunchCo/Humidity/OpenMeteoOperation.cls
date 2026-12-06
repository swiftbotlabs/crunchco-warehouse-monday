/// Business operation: calls the Open-Meteo forecast API (no key needed) for the warehouse
/// coordinates taken from SC_Data.Location, and returns the hourly JSON.
Class CrunchCo.Humidity.OpenMeteoOperation Extends Ens.BusinessOperation
{

Parameter ADAPTER = "EnsLib.HTTP.OutboundAdapter";

Property Adapter As EnsLib.HTTP.OutboundAdapter;

Parameter INVOCATION = "Queue";

/// Largest response accepted (bytes).
Parameter MAXBYTES = 1000000;

Method Fetch(pRequest As CrunchCo.Humidity.FetchRequest, Output pResponse As CrunchCo.Humidity.WeatherResponse) As %Status
{
    set sc = ##class(CrunchCo.Humidity.Pipeline).WarehouseLatLon(.lat, .lon)
    quit:$$$ISERR(sc) sc
    set path = "/v1/forecast?latitude="_lat_"&longitude="_lon_"&hourly=relative_humidity_2m,temperature_2m,dew_point_2m,precipitation&past_days=1&forecast_days=3&timezone=America%2FNew_York"
    set sc = ..Adapter.GetURL(path, .http)
    quit:$$$ISERR(sc) sc
    if http.StatusCode '= 200 quit $$$ERROR($$$GeneralError, "Open-Meteo HTTP "_http.StatusCode)
    if '$isobject(http.Data) || (http.Data.Size > ..#MAXBYTES) quit $$$ERROR($$$GeneralError, "Open-Meteo response empty or too large")
    set json = http.Data.Read(..#MAXBYTES)
    try { set obj = {}.%FromJSON(json) } catch { quit }
    if '$isobject($get(obj)) || '$isobject(obj.hourly) quit $$$ERROR($$$GeneralError, "Open-Meteo response is not the expected JSON")
    set pResponse = ##class(CrunchCo.Humidity.WeatherResponse).%New()
    do pResponse.Payload.Write(json)
    // local time of the warehouse = UTC now + the offset Open-Meteo reports for the time zone
    set utc = $ztimestamp, secs = $piece(utc, ",", 1) * 86400 + $piece(utc, ",", 2) + obj."utc_offset_seconds"
    set pResponse.FetchedAt = $translate($extract($zdatetime((secs \ 86400)_","_(secs # 86400), 3), 1, 16), " ", "T")
    quit $$$OK
}

XData MessageMap
{
<MapItems>
  <MapItem MessageType="CrunchCo.Humidity.FetchRequest">
    <Method>Fetch</Method>
  </MapItem>
</MapItems>
}

}
