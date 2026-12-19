/// Supplier on-time delivery, one fact per supply shipment, measured two ways:
///  - "kept its promise" (dimension promise): delivered on or before the delivery date the supplier
///    committed to (SupplyShipment.committedTimeOfArrival); KPI SupplierOnTimeDelivery.
///  - "met our need" (dimension otd): delivered on or before the requested delivery date of the
///    purchase order(s) the shipment fills; KPI SupplierNeedDateMet.
Class CrunchCo.BI.SupplierDeliveryCube Extends %DeepSee.CubeDefinition [ DependsOn = (SC.Data.SupplyShipment, CrunchCo.BI.Util) ]
{

XData Cube [ XMLNamespace = "http://www.intersystems.com/deepsee" ]
{
<cube xmlns="http://www.intersystems.com/deepsee" name="CrunchCoSupplierDelivery" displayName="CrunchCo Supplier Delivery"
 description="Supply shipments: kept the supplier's committed date, and met the purchase order requested date"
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
  <dimension name="promise" displayName="Kept its promise (committed date)" hasAll="false">
    <hierarchy name="H1">
      <level name="status" displayName="Kept its promise (committed date)" sourceExpression="##class(CrunchCo.BI.Util).ShipmentPromiseStatus(%source.uid)" nullReplacement="Unknown"/>
    </hierarchy>
  </dimension>
  <dimension name="otd" displayName="Met our need (PO requested date)" hasAll="false">
    <hierarchy name="H1">
      <level name="status" displayName="Met our need (PO requested date)" sourceExpression="##class(CrunchCo.BI.Util).ShipmentOTDStatus(%source.uid)" nullReplacement="Unknown"/>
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
  <measure name="daysLate" displayName="Days after our requested date" sourceExpression="##class(CrunchCo.BI.Util).ShipmentDaysLate(%source.uid)" aggregate="AVG" type="number" formatString="#.#"/>
  <measure name="lateShipments" displayName="Late for our need" sourceExpression="##class(CrunchCo.BI.Util).ShipmentIsLate(%source.uid)" aggregate="SUM" type="integer"/>
  <measure name="daysLateVsCommitted" displayName="Days after the committed date" sourceExpression="##class(CrunchCo.BI.Util).ShipmentDaysLateVsCommitted(%source.uid)" aggregate="AVG" type="number" formatString="#.#"/>
  <measure name="missedPromises" displayName="Missed promises" sourceExpression="##class(CrunchCo.BI.Util).ShipmentMissedPromise(%source.uid)" aggregate="SUM" type="integer"/>
  <listing name="Shipments" fieldList="uid,supplierId,status,actualShipDate,estimatedTimeOfArrival,actualTimeOfArrival,committedTimeOfArrival,requestedTimeOfArrival,carrierId"/>
</cube>
}

}
