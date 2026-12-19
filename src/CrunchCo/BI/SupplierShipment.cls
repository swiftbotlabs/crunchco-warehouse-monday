/// SQL view CrunchCo_BI.SupplierShipment for external BI tools (Superset, Power BI, Tableau over ODBC/JDBC):
/// one row per supply shipment with both lateness measures, "kept its promise" (vs the supplier's committed date)
/// and "met our need" (vs the date on our purchase order), plus units and value at purchase cost. The flags are
/// 0/1 so a BI tool can sum them: SUM(KeptPromise) / SUM(Delivered) is KPI SupplierOnTimeDelivery,
/// SUM(MetNeed) / SUM(Delivered) is KPI SupplierNeedDateMet. Live: it reads SC_Data on every query.
Class CrunchCo.BI.SupplierShipment [ ClassType = view, CompileAfter = CrunchCo.BI.SQL, DdlAllowed, Not ProcedureBlock, SqlTableName = SupplierShipment, ViewQuery = {
SELECT b.Shipment, b.Supplier, b.SupplierType, b.Carrier, b.PurchaseOrder, b.Parts, b.Units, b.ValueUSD,
  b.Promised, b.Needed, b.Arrived, b.ETA, b.State, b.PromiseStatus, b.NeedStatus, b.DaysLateVsPromise, b.DaysLateVsNeed,
  CASE WHEN b.State = 'Delivered' THEN 1 ELSE 0 END AS Delivered,
  CASE WHEN b.PromiseStatus = 'Kept' THEN 1 ELSE 0 END AS KeptPromise,
  CASE WHEN b.NeedStatus = 'On time' THEN 1 ELSE 0 END AS MetNeed,
  CASE WHEN b.PromiseStatus IN ('Missed', 'In transit - will miss') THEN 1 ELSE 0 END AS LateVsPromise,
  CASE WHEN b.NeedStatus IN ('Late', 'In transit - late') THEN 1 ELSE 0 END AS LateVsNeed,
  CASE WHEN b.PromiseStatus = 'In transit - will miss' THEN 1 ELSE 0 END AS LateOnRoad,
  CASE WHEN b.PromiseStatus = 'In transit - will miss' AND b.Needed < CrunchCo_BI.AsOfDate() THEN 1 ELSE 0 END AS PastNeedDate
FROM (
  SELECT s.uid AS Shipment, %EXACT(sup.name) AS Supplier, %EXACT(sup.type) AS SupplierType, %EXACT(car.name) AS Carrier,
    CrunchCo_BI.ShipmentOrders(s.uid) AS PurchaseOrder,
    CrunchCo_BI.ShipmentParts(s.uid) AS Parts,
    CrunchCo_BI.ShipmentUnits(s.uid) AS Units,
    CrunchCo_BI.ShipmentValue(s.uid) AS ValueUSD,
    CAST(s.committedTimeOfArrival AS DATE) AS Promised,
    CrunchCo_BI.ShipmentNeedDate(s.uid) AS Needed,
    CAST(s.actualTimeOfArrival AS DATE) AS Arrived,
    CAST(s.estimatedTimeOfArrival AS DATE) AS ETA,
    CASE WHEN s.actualTimeOfArrival IS NULL THEN 'In transit' ELSE 'Delivered' END AS State,
    CrunchCo_BI.ShipmentPromiseStatus(s.uid) AS PromiseStatus,
    CrunchCo_BI.ShipmentNeedStatus(s.uid) AS NeedStatus,
    CrunchCo_BI.DaysLateVsPromise(s.uid) AS DaysLateVsPromise,
    CrunchCo_BI.DaysLateVsNeed(s.uid) AS DaysLateVsNeed
  FROM SC_Data.SupplyShipment s
  LEFT JOIN SC_Data.Supplier sup ON sup.uid = s.supplierId
  LEFT JOIN SC_Data.Carrier car ON car.uid = s.carrierId
) b
} ]
{

}
