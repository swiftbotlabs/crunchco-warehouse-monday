/// Delivered supply shipments only: the same dimensions and measures as CrunchCoSupplierDelivery
/// (inherited), restricted to shipments that have arrived. The two supplier percentage KPIs use it,
/// because SCO 2026.1-1.7.3 answers a percentage KPI breakdown with HTTP 500 <DIVIDE> when any member
/// of the breakdown dimension has a zero base (here: the empty delivery week of shipments still in
/// transit). With only delivered facts every delivery week has a base, so the week breakdown works.
Class CrunchCo.BI.SupplierDeliveredCube Extends %DeepSee.CubeDefinition [ DependsOn = (CrunchCo.BI.SupplierDeliveryCube, CrunchCo.BI.Util) ]
{

XData Cube [ XMLNamespace = "http://www.intersystems.com/deepsee" ]
{
<cube xmlns="http://www.intersystems.com/deepsee" name="CrunchCoSupplierDelivered" displayName="CrunchCo Supplier Deliveries (delivered)"
 description="Delivered supply shipments: kept the supplier's committed date, and met the purchase order requested date"
 inheritsFrom="CrunchCoSupplierDelivery" sourceClass="SC.Data.SupplyShipment" buildRestriction="actualTimeOfArrival IS NOT NULL"
 countMeasureName="%COUNT" defaultListing="Shipments" disabled="false">
</cube>
}

}
