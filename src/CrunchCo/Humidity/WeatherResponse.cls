/// Raw Open-Meteo hourly JSON plus the local fetch time.
Class CrunchCo.Humidity.WeatherResponse Extends Ens.Response
{

Property Payload As %Stream.GlobalCharacter;

/// Warehouse local time of the fetch, YYYY-MM-DDTHH:MM
Property FetchedAt As %String;

Storage Default
{
<Data name="WeatherResponseDefaultData">
<Subscript>"WeatherResponse"</Subscript>
<Value name="1">
<Value>Payload</Value>
</Value>
<Value name="2">
<Value>FetchedAt</Value>
</Value>
</Data>
<DefaultData>WeatherResponseDefaultData</DefaultData>
<Type>%Storage.Persistent</Type>
}

}
