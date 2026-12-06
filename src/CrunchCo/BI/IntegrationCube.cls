/// Errors, warnings and alerts from the interoperability event log (Ens.Util.Log) of the SCO
/// production, grouped by production item and by error "signature" (the message text with
/// numbers, ids and quoted values removed), so a burst of identical errors is one line with a
/// count. Implements the community idea DPI-I-772 ("error stats" visualizer for a production).
/// Only the last 7 days are loaded; the cube is rebuilt by CrunchCo.BI.Util.RefreshIntegrationCube().
Class CrunchCo.BI.IntegrationCube Extends %DeepSee.CubeDefinition [ DependsOn = CrunchCo.BI.Util ]
{

XData Cube [ XMLNamespace = "http://www.intersystems.com/deepsee" ]
{
<cube xmlns="http://www.intersystems.com/deepsee" name="CrunchCoIntegrationEvents" displayName="CrunchCo Integration Events"
 description="Production errors, warnings and alerts of the last 7 days, by item and error type" sourceClass="Ens.Util.Log"
 buildRestriction="Type IN (2,3,6) AND TimeLogged >= DATEADD('dd',-7,GETUTCDATE())"
 countMeasureName="%COUNT" defaultListing="Events" disabled="false">
  <dimension name="age" displayName="Age" hasAll="false">
    <hierarchy name="H1">
      <level name="age" displayName="Age" sourceExpression="##class(CrunchCo.BI.Util).LogAge(%source.TimeLogged)"/>
    </hierarchy>
  </dimension>
  <dimension name="severity" displayName="Severity" hasAll="false">
    <hierarchy name="H1">
      <level name="severity" displayName="Severity" sourceExpression="##class(CrunchCo.BI.Util).LogSeverity(%source.Type)"/>
    </hierarchy>
  </dimension>
  <dimension name="item" displayName="Production item" hasAll="false">
    <hierarchy name="H1">
      <level name="item" displayName="Production item" sourceExpression="$select(%source.ConfigName=&quot;&quot;:&quot;(no item)&quot;,1:%source.ConfigName)"/>
    </hierarchy>
  </dimension>
  <dimension name="signature" displayName="Error type" hasAll="false">
    <hierarchy name="H1">
      <level name="signature" displayName="Error type" sourceExpression="##class(CrunchCo.BI.Util).ErrorSignature(%source.Text)"/>
    </hierarchy>
  </dimension>
  <dimension name="logged" displayName="Logged" sourceProperty="TimeLogged" type="time" hasAll="false">
    <hierarchy name="H1">
      <level name="day" displayName="Day" timeFunction="DayMonthYear"/>
    </hierarchy>
  </dimension>
  <listing name="Events" fieldList="ID,TimeLogged,ConfigName,SourceClass,SourceMethod,Text"/>
</cube>
}

}
