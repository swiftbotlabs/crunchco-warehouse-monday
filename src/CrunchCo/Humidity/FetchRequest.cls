/// Ask the humidity integration to ingest weather for the warehouse.
Class CrunchCo.Humidity.FetchRequest Extends Ens.Request
{

/// "live" (Open-Meteo, recorded file as fallback) or "recorded" (recorded file only).
/// auto = the configured weather mode (CrunchCo.Config WEATHERMODE); demo, live or recorded force one.
Property Source As %String(VALUELIST = ",auto,demo,live,recorded") [ InitialExpression = "auto" ];

Storage Default
{
<Data name="FetchRequestDefaultData">
<Subscript>"FetchRequest"</Subscript>
<Value name="1">
<Value>Source</Value>
</Value>
</Data>
<DefaultData>FetchRequestDefaultData</DefaultData>
<Type>%Storage.Persistent</Type>
}

}
