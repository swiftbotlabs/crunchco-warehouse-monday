/// One hourly weather reading (observed or forecast) for a warehouse location, ingested from
/// Open-Meteo by the CrunchCo humidity integration, with the estimated dock-zone humidity.
Class CrunchCo.Data.HumidityReading Extends (%Persistent, %JSON.Adaptor)
{

/// locationId|source|readingTime (source: demo, live or recorded, so the demo replay and live data never mix)
Property uid As %String(MAXLEN = 80) [ Required ];

Index uidIdx On uid [ Unique ];

Property locationId As %String(MAXLEN = 64) [ Required ];

/// Local time of the reading hour (warehouse time zone).
Property readingTime As %TimeStamp [ Required ];

Index readingTimeIdx On readingTime;

Property outdoorTempC As %Numeric(SCALE = 1);

Property outdoorRH As %Numeric(SCALE = 0);

Property dewPointC As %Numeric(SCALE = 1);

Property precipitationMm As %Numeric(SCALE = 1);

/// Estimated relative humidity (%) of outside air once it reaches the dock-zone temperature.
Property dockRH As %Numeric(SCALE = 0);

/// 1 when the hour is after the time the batch was fetched (a forecast), 0 when observed.
Property isForecast As %Boolean;

/// live = fetched from Open-Meteo, recorded = loaded from the recorded file.
Property source As %String(VALUELIST = ",live,recorded,demo");

/// Local time the batch this reading belongs to was fetched (or recorded).
Property fetchedAt As %TimeStamp;

Storage Default
{
<Data name="HumidityReadingDefaultData">
<Value name="1">
<Value>%%CLASSNAME</Value>
</Value>
<Value name="2">
<Value>uid</Value>
</Value>
<Value name="3">
<Value>locationId</Value>
</Value>
<Value name="4">
<Value>readingTime</Value>
</Value>
<Value name="5">
<Value>outdoorTempC</Value>
</Value>
<Value name="6">
<Value>outdoorRH</Value>
</Value>
<Value name="7">
<Value>dewPointC</Value>
</Value>
<Value name="8">
<Value>precipitationMm</Value>
</Value>
<Value name="9">
<Value>dockRH</Value>
</Value>
<Value name="10">
<Value>isForecast</Value>
</Value>
<Value name="11">
<Value>source</Value>
</Value>
<Value name="12">
<Value>fetchedAt</Value>
</Value>
</Data>
<DataLocation>^CrunchCo.Data.HumidityReadingD</DataLocation>
<DefaultData>HumidityReadingDefaultData</DefaultData>
<IdLocation>^CrunchCo.Data.HumidityReadingD</IdLocation>
<IndexLocation>^CrunchCo.Data.HumidityReadingI</IndexLocation>
<StreamLocation>^CrunchCo.Data.HumidityReadingS</StreamLocation>
<Type>%Storage.Persistent</Type>
}

}
