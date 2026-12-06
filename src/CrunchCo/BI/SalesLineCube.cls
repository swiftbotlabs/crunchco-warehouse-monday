/// Store order lines: revenue by gift basket.
Class CrunchCo.BI.SalesLineCube Extends %DeepSee.CubeDefinition [ DependsOn = (SC.Data.SalesOrderLine, CrunchCo.BI.Util) ]
{

XData Cube [ XMLNamespace = "http://www.intersystems.com/deepsee" ]
{
<cube xmlns="http://www.intersystems.com/deepsee" name="CrunchCoSalesLines" displayName="CrunchCo Revenue"
 description="Store order lines (revenue by product)" sourceClass="SC.Data.SalesOrderLine" countMeasureName="%COUNT"
 defaultListing="Lines" disabled="false">
  <dimension name="product" displayName="Product" hasAll="false">
    <hierarchy name="H1">
      <level name="name" displayName="Product" sourceExpression="##class(CrunchCo.BI.Util).ProductName(%source.productId)"/>
    </hierarchy>
  </dimension>
  <dimension name="orderPlaced" displayName="Order placed" sourceExpression="##class(CrunchCo.BI.Util).OrderPlacedDate(%source.salesOrderId)" type="time" hasAll="false">
    <hierarchy name="H1">
      <level name="week" displayName="Week" timeFunction="WeekYear"/>
      <level name="day" displayName="Day" timeFunction="DayMonthYear"/>
    </hierarchy>
  </dimension>
  <measure name="revenue" displayName="Revenue" sourceProperty="value" aggregate="SUM" type="number" formatString="$#,#"/>
  <measure name="units" displayName="Units" sourceProperty="quantity" aggregate="SUM" type="number"/>
  <listing name="Lines" fieldList="uid,salesOrderId,productId,quantity,value"/>
</cube>
}

}
