/// Store (sales) orders with their late status relative to the business date.
Class CrunchCo.BI.SalesOrderCube Extends %DeepSee.CubeDefinition [ DependsOn = (SC.Data.SalesOrder, CrunchCo.BI.Util) ]
{

XData Cube [ XMLNamespace = "http://www.intersystems.com/deepsee" ]
{
<cube xmlns="http://www.intersystems.com/deepsee" name="CrunchCoSalesOrders" displayName="CrunchCo Store Orders"
 description="Store orders with late status" sourceClass="SC.Data.SalesOrder" countMeasureName="%COUNT"
 defaultListing="Orders" disabled="false">
  <dimension name="late" displayName="Late status" hasAll="false">
    <hierarchy name="H1">
      <level name="status" displayName="Late status" sourceExpression="##class(CrunchCo.BI.Util).SalesOrderLateStatus(%source.uid)"/>
    </hierarchy>
  </dimension>
  <dimension name="lateFlag" displayName="Late?" hasAll="false">
    <hierarchy name="H1">
      <level name="flag" displayName="Late?" sourceExpression="##class(CrunchCo.BI.Util).SalesOrderLateFlag(%source.uid)"/>
    </hierarchy>
  </dimension>
  <dimension name="customer" displayName="Store" hasAll="false">
    <hierarchy name="H1">
      <level name="name" displayName="Store" sourceExpression="##class(CrunchCo.BI.Util).CustomerName(%source.customerId)"/>
    </hierarchy>
  </dimension>
  <dimension name="orderStatus" displayName="Order status" hasAll="false">
    <hierarchy name="H1">
      <level name="status" displayName="Order status" sourceProperty="orderStatus"/>
    </hierarchy>
  </dimension>
  <dimension name="committedShip" displayName="Committed ship date" sourceProperty="committedShipDate" type="time" hasAll="false">
    <hierarchy name="H1">
      <level name="day" displayName="Day" timeFunction="DayMonthYear"/>
    </hierarchy>
  </dimension>
  <measure name="orderValue" displayName="Order value" sourceProperty="orderValue" aggregate="SUM" type="number" formatString="$#,#"/>
  <listing name="Orders" fieldList="uid,customerId,orderStatus,orderPlacedDate,committedShipDate,committedDeliveryDate,orderValue"/>
</cube>
}

}
