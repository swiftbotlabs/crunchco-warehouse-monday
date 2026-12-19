/// SQL functions behind the views that an external BI tool reads (schema CrunchCo_BI: SupplierShipment, WhomToCall;
/// the Superset report in bi/). Each one calls the rule the SCO KPIs and the dashboard already use (CrunchCo.BI.Util),
/// so a number in the BI report is the same number as on the dashboard and in SCO's KPI API.
/// Read-only: nothing here writes.
Class CrunchCo.BI.SQL [ Abstract ]
{

/// "Kept its promise" status of a supply shipment: Kept, Missed, In transit - will miss, In transit - on track,
/// No commitment (rule of KPI SupplierOnTimeDelivery).
ClassMethod PromiseStatus(shipment As %String) As %String(MAXLEN=40) [ SqlName = ShipmentPromiseStatus, SqlProc ]
{
    quit ##class(CrunchCo.BI.Util).ShipmentPromiseStatus(shipment)
}

/// "Met our need" status: On time, Late, In transit - late, In transit - on track (rule of KPI SupplierNeedDateMet).
ClassMethod NeedStatus(shipment As %String) As %String(MAXLEN=40) [ SqlName = ShipmentNeedStatus, SqlProc ]
{
    quit ##class(CrunchCo.BI.Util).ShipmentOTDStatus(shipment)
}

/// The date we asked for: the earliest requested delivery date of the purchase orders on the shipment.
ClassMethod NeedDate(shipment As %String) As %Date [ SqlName = ShipmentNeedDate, SqlProc ]
{
    quit ##class(CrunchCo.BI.Util).ShipmentRequestedDay(shipment)
}

/// Units on the shipment (sum of SupplyShipmentLine.quantityShipped).
ClassMethod Units(shipment As %String) As %Integer [ SqlName = ShipmentUnits, SqlProc ]
{
    &sql(SELECT SUM(quantityShipped) INTO :q FROM SC_Data.SupplyShipmentLine WHERE supplyShipmentId = :shipment)
    quit $select(SQLCODE = 0: +q, 1: 0)
}

/// Value of the shipment at purchase cost: each line's units x its purchase order line's value / quantity
/// (the dataset's Value and Quantity fields; the same arithmetic as CrunchCo.API.Cost.Suppliers).
ClassMethod Value(shipment As %String) As %Numeric [ SqlName = ShipmentValue, SqlProc ]
{
    // embedded SQL (not dynamic): a BI reader with SELECT on the views only must be able to run it
    set usd = 0
    &sql(DECLARE cv CURSOR FOR SELECT l.quantityShipped, pol.value, pol.quantity INTO :q, :v, :pq
         FROM SC_Data.SupplyShipmentLine l LEFT JOIN SC_Data.PurchaseOrderLine pol ON pol.uid = l.purchaseOrderLineId
         WHERE l.supplyShipmentId = :shipment)
    &sql(OPEN cv)
    for { &sql(FETCH cv) quit:SQLCODE'=0  set:+pq usd = usd + (q * v / pq) }
    &sql(CLOSE cv)
    quit usd
}

/// Purchase orders on the shipment (from its lines), comma separated.
ClassMethod Orders(shipment As %String) As %String(MAXLEN=500) [ SqlName = ShipmentOrders, SqlProc ]
{
    set out = ""
    &sql(DECLARE co CURSOR FOR SELECT DISTINCT %EXACT(purchaseOrderId) INTO :po FROM SC_Data.SupplyShipmentLine
         WHERE supplyShipmentId = :shipment ORDER BY 1)
    &sql(OPEN co)
    for { &sql(FETCH co) quit:SQLCODE'=0  set:po'="" out = out_$select(out = "": "", 1: ", ")_po }
    &sql(CLOSE co)
    quit $extract(out, 1, 500)
}

/// Product names on the shipment, comma separated.
ClassMethod Parts(shipment As %String) As %String(MAXLEN=1000) [ SqlName = ShipmentParts, SqlProc ]
{
    set out = ""
    &sql(DECLARE cp CURSOR FOR SELECT DISTINCT %EXACT(productId) INTO :pid FROM SC_Data.SupplyShipmentLine
         WHERE supplyShipmentId = :shipment ORDER BY 1)
    &sql(OPEN cp)
    for { &sql(FETCH cp) quit:SQLCODE'=0  set out = out_$select(out = "": "", 1: ", ")_##class(CrunchCo.BI.Util).ProductName(pid) }
    &sql(CLOSE cp)
    quit $extract(out, 1, 1000)
}

/// Days after the supplier's committed date: delivered = arrival - promise, in transit = ETA - promise;
/// 0 when on time, "" without a promise.
ClassMethod DaysLateVsPromise(shipment As %String) As %Integer [ SqlName = DaysLateVsPromise, SqlProc ]
{
    &sql(SELECT actualTimeOfArrival, estimatedTimeOfArrival, committedTimeOfArrival INTO :ata, :eta, :com FROM SC_Data.SupplyShipment WHERE uid = :shipment)
    quit:(SQLCODE '= 0) ""
    quit ..Late(##class(CrunchCo.BI.Util).DayOf($select(ata '= "": ata, 1: eta)), ##class(CrunchCo.BI.Util).DayOf(com))
}

/// Days after the date we asked for (the PO requested date): delivered = arrival - need date, in transit =
/// ETA - need date; 0 when on time, "" without a date.
ClassMethod DaysLateVsNeed(shipment As %String) As %Integer [ SqlName = DaysLateVsNeed, SqlProc ]
{
    &sql(SELECT actualTimeOfArrival, estimatedTimeOfArrival INTO :ata, :eta FROM SC_Data.SupplyShipment WHERE uid = :shipment)
    quit:(SQLCODE '= 0) ""
    quit ..Late(##class(CrunchCo.BI.Util).DayOf($select(ata '= "": ata, 1: eta)), ##class(CrunchCo.BI.Util).ShipmentRequestedDay(shipment))
}

/// Pure: whole days from the target day to the actual (or expected) day, 0 when on or before, "" if either is missing.
ClassMethod Late(actualDay As %Integer, targetDay As %Integer) As %Integer
{
    quit:((actualDay = "") || (targetDay = "")) ""
    quit $select(actualDay > targetDay: actualDay - targetDay, 1: 0)
}

/// The demo's "today" (CrunchCo.Config.AsOf), as a date.
ClassMethod AsOf() As %Date [ SqlName = AsOfDate, SqlProc ]
{
    quit ##class(CrunchCo.Config).AsOfH()
}

/// Warning threshold of an SCO KPI definition (the same number the dashboard uses), "" if there is none.
ClassMethod KpiWarning(kpi As %String) As %Numeric [ SqlName = KpiWarning, SqlProc ]
{
    // SCO's own KPI definition table (what SC.Core.API.KPI.KpiApiImpl.GetKpiDefinitionByName returns), read with
    // embedded SQL: that API class needs a REST context and SQL privileges a BI reader does not have
    &sql(SELECT warningThreshold INTO :w FROM SC_Core_Analytics_KPI.KpiDefinition WHERE name = :kpi)
    quit $select(SQLCODE = 0: w, 1: "")
}

/// The dashboard's call rule for one supplier (CrunchCo.API.Monday.SupplierActions): below the warning threshold of
/// both supplier KPIs = "Call now"; below the promise threshold only = "Ask for dates they can keep"; else "No call".
ClassMethod CallAction(keptPct As %Numeric, needPct As %Numeric) As %String(MAXLEN=40) [ SqlName = CallAction, SqlProc ]
{
    quit ..Action(keptPct, needPct, ..KpiWarning("SupplierOnTimeDelivery"), ..KpiWarning("SupplierNeedDateMet"))
}

/// Pure rule behind CallAction.
ClassMethod Action(keptPct, needPct, warn, needWarn) As %String
{
    quit:((keptPct = "") || (warn = "") || (keptPct >= warn)) "No call"
    quit $select((needPct '= "") && (needWarn '= "") && (needPct < needWarn): "Call now", 1: "Ask for dates they can keep")
}

/// Sort key for "whom to call", the dashboard's own scores: Call now = 75 + (warning - kept%) / 10, Ask for dates = 68,
/// No call = 0. Higher = call first.
ClassMethod CallPriority(keptPct As %Numeric, needPct As %Numeric) As %Numeric(SCALE=2) [ SqlName = CallPriority, SqlProc ]
{
    set warn = ..KpiWarning("SupplierOnTimeDelivery"), a = ..Action(keptPct, needPct, warn, ..KpiWarning("SupplierNeedDateMet"))
    quit $case(a, "Call now": 75 + $normalize((warn - keptPct) / 10, 2), "Ask for dates they can keep": 68, : 0)
}

}
