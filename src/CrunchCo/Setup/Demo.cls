/// Demo helpers for showing the integration-health panel with real errors.
///   do ##class(CrunchCo.Setup.Demo).WeatherFeedOutage(1)   point the Open-Meteo operation at a host that cannot resolve
///   (switch to live weather and press "Refresh weather": the operation logs real errors, the process falls back)
///   do ##class(CrunchCo.Setup.Demo).WeatherFeedOutage(0)   restore api.open-meteo.com
/// The ".invalid" top-level domain is reserved (RFC 2606) and never resolves, so no other host is contacted.
Class CrunchCo.Setup.Demo
{

Parameter GOODHOST = "api.open-meteo.com";

Parameter BADHOST = "weather-feed-outage.invalid";

ClassMethod WeatherFeedOutage(on As %Boolean = 1) As %Status
{
    set prod = ##class(Ens.Config.Production).%OpenId(##class(CrunchCo.Setup.Installer).#PRODUCTION)
    quit:'$isobject(prod) $$$ERROR($$$GeneralError, "SCO production not found")
    set item = ""
    for i=1:1:prod.Items.Count() { if prod.Items.GetAt(i).Name = "CrunchCo Open-Meteo" set item = prod.Items.GetAt(i) quit }
    quit:'$isobject(item) $$$ERROR($$$GeneralError, "Item CrunchCo Open-Meteo not found")
    set host = $select(on: ..#BADHOST, 1: ..#GOODHOST), found = 0
    for k=1:1:item.Settings.Count() { set s = item.Settings.GetAt(k) if s.Name = "HTTPServer" set s.Value = host, found = 1 }
    if 'found { set s = ##class(Ens.Config.Setting).%New(), s.Name = "HTTPServer", s.Value = host, s.Target = "Adapter" do item.Settings.Insert(s) }
    set sc = prod.%Save()
    quit:$$$ISERR(sc) sc
    quit ##class(Ens.Director).UpdateProduction()
}

}
