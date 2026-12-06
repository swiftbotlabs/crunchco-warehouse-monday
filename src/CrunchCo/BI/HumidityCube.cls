/// Hourly warehouse humidity (observed + forecast) from the Open-Meteo integration.
Class CrunchCo.BI.HumidityCube Extends %DeepSee.CubeDefinition [ DependsOn = (CrunchCo.Data.HumidityReading, CrunchCo.BI.Util) ]
{

XData Cube [ XMLNamespace = "http://www.intersystems.com/deepsee" ]
{
<cube xmlns="http://www.intersystems.com/deepsee" name="CrunchCoHumidity" displayName="CrunchCo Humidity"
 description="Hourly outdoor weather and estimated dock-zone humidity" sourceClass="CrunchCo.Data.HumidityReading"
 countMeasureName="%COUNT" defaultListing="Readings" disabled="false">
  <dimension name="horizon" displayName="Horizon" hasAll="false">
    <hierarchy name="H1">
      <level name="h" displayName="Horizon" sourceExpression="##class(CrunchCo.BI.Util).HumidityHorizon(%source.readingTime,%source.source)"/>
    </hierarchy>
  </dimension>
  <dimension name="band" displayName="Dock humidity band" hasAll="false">
    <hierarchy name="H1">
      <level name="band" displayName="Dock humidity band" sourceExpression="##class(CrunchCo.BI.Util).HumidityBand(%source.dockRH)"/>
    </hierarchy>
  </dimension>
  <dimension name="readingTime" displayName="Reading time" sourceProperty="readingTime" type="time" hasAll="false">
    <hierarchy name="H1">
      <level name="day" displayName="Day" timeFunction="DayMonthYear"/>
      <level name="hour" displayName="Hour" timeFunction="HourNumber"/>
    </hierarchy>
  </dimension>
  <measure name="peakDockRH" displayName="Peak dock RH %" sourceProperty="dockRH" aggregate="MAX" type="number"/>
  <measure name="avgDockRH" displayName="Avg dock RH %" sourceProperty="dockRH" aggregate="AVG" type="number" formatString="#"/>
  <measure name="peakOutdoorRH" displayName="Peak outdoor RH %" sourceProperty="outdoorRH" aggregate="MAX" type="number"/>
  <measure name="maxDewPoint" displayName="Max dew point C" sourceProperty="dewPointC" aggregate="MAX" type="number"/>
  <listing name="Readings" fieldList="uid,readingTime,outdoorTempC,outdoorRH,dewPointC,dockRH,isForecast,source"/>
</cube>
}

}
