/// Supplier on-time delivery (OTD), one fact per supply shipment.
/// "On time" = delivered on or before the requested delivery date of the purchase order(s)
/// the shipment fills (purchase orders + supply shipments, as the contest asks).
Class CrunchCo.BI.SupplierDeliveryCube Extends %DeepSee.CubeDefinition [ DependsOn = (SC.Data.SupplyShipment, CrunchCo.BI.Util) ]
{

XData Cube [ XMLNamespace = "http://www.intersystems.com/deepsee" ]
{
<cube xmlns="http://www.intersystems.com/deepsee" name="CrunchCoSupplierDelivery" displayName="CrunchCo Supplier Delivery"
 description="Supply shipments with on-time status against the purchase order requested date"
 sourceClass="SC.Data.SupplyShipment" countMeasureName="%COUNT" defaultListing="Shipments" disabled="false">
  <dimension name="supplier" displayName="Supplier" hasAll="false">
    <hierarchy name="H1">
      <level name="name" displayName="Supplier" sourceExpression="##class(CrunchCo.BI.Util).SupplierName(%source.supplierId)" nullReplacement="Unknown"/>
    </hierarchy>
  </dimension>
  <dimension name="arrival" displayName="Delivered / in transit" hasAll="false">
    <hierarchy name="H1">
      <level name="state" displayName="Delivered / in transit" sourceExpression="##class(CrunchCo.BI.Util).ShipmentState(%source.actualTimeOfArrival)"/>
    </hierarchy>
  </dimension>
  <dimension name="otd" displayName="On-time status" hasAll="false">
    <hierarchy name="H1">
      <level name="status" displayName="On-time status" sourceExpression="##class(CrunchCo.BI.Util).ShipmentOTDStatus(%source.uid)" nullReplacement="Unknown"/>
    </hierarchy>
  </dimension>
  <dimension name="carrier" displayName="Carrier" hasAll="false">
    <hierarchy name="H1">
      <level name="name" displayName="Carrier" sourceExpression="##class(SC.Core.Util.CubeUtil).getCarrierName(%source.carrierId)" nullReplacement="Unknown"/>
    </hierarchy>
  </dimension>
  <dimension name="deliveryDate" displayName="Delivery date" sourceProperty="actualTimeOfArrival" type="time" hasAll="false">
    <hierarchy name="H1">
      <level name="month" displayName="Month" timeFunction="MonthYear"/>
      <level name="week" displayName="Week" timeFunction="WeekYear"/>
      <level name="day" displayName="Day" timeFunction="DayMonthYear"/>
    </hierarchy>
  </dimension>
  <measure name="daysLate" displayName="Days late" sourceExpression="##class(CrunchCo.BI.Util).ShipmentDaysLate(%source.uid)" aggregate="AVG" type="number" formatString="#.#"/>
  <measure name="lateShipments" displayName="Late shipments" sourceExpression="##class(CrunchCo.BI.Util).ShipmentIsLate(%source.uid)" aggregate="SUM" type="integer"/>
  <listing name="Shipments" fieldList="uid,supplierId,status,actualShipDate,estimatedTimeOfArrival,actualTimeOfArrival,requestedTimeOfArrival,carrierId"/>
</cube>
}

}
