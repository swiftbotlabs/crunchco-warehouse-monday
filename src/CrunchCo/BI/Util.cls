/// Helper functions used by the CrunchCo cubes (sourceExpression) and by the REST API.
/// All "relative to today" logic uses CrunchCo.Config.AsOf() (default 2026-12-11).
Class CrunchCo.BI.Util
{

/// Day number ($horolog) of an ODBC date or timestamp; "" when empty or invalid.
ClassMethod DayOf(ts As %String) As %Integer [ CodeMode = expression ]
{
$select(ts = "": "", 1: $zdateh($extract(ts, 1, 10), 3, , , , , , , ""))
}

ClassMethod SupplierName(id As %String) As %String
{
    quit:id="" ""
    &sql(SELECT name INTO :n FROM SC_Data.Supplier WHERE uid = :id)
    quit $select(SQLCODE = 0: n, 1: id)
}

ClassMethod CustomerName(id As %String) As %String
{
    quit:id="" ""
    &sql(SELECT name INTO :n FROM SC_Data.Customer WHERE uid = :id)
    quit $select(SQLCODE = 0: n, 1: id)
}

ClassMethod ProductName(id As %String) As %String
{
    quit:id="" ""
    &sql(SELECT name INTO :n FROM SC_Data.Product WHERE uid = :id)
    quit $select(SQLCODE = 0: n, 1: id)
}

ClassMethod ProductCategory(id As %String) As %String
{
    quit:id="" ""
    &sql(SELECT productCategory INTO :n FROM SC_Data.Product WHERE uid = :id)
    quit $select(SQLCODE = 0: n, 1: "")
}

/// Average purchase price per unit of a part, from its purchase order lines (value / quantity).
ClassMethod UnitCost(productId As %String) As %Numeric
{
    quit:productId="" 0
    if $data(^||CrunchCo.UnitCost(productId), c) quit c
    &sql(SELECT SUM(value) / NULLIF(SUM(quantity), 0) INTO :c FROM SC_Data.PurchaseOrderLine WHERE productId = :productId)
    set c = $select(SQLCODE = 0: +$fnumber(+c, "", 4), 1: 0)
    set ^||CrunchCo.UnitCost(productId) = c
    quit c
}

/// The date the warehouse asked for: earliest requested delivery date of the purchase orders
/// a supply shipment fills (falls back to the shipment's own requestedTimeOfArrival).
ClassMethod ShipmentRequestedDay(shipmentUid As %String) As %Integer
{
    &sql(SELECT MIN(po.requestedDeliveryDate) INTO :req
         FROM SC_Data.SupplyShipmentLine l JOIN SC_Data.PurchaseOrder po ON po.uid = l.purchaseOrderId
         WHERE l.supplyShipmentId = :shipmentUid)
    if (SQLCODE '= 0) || (req = "") {
        &sql(SELECT requestedTimeOfArrival INTO :req FROM SC_Data.SupplyShipment WHERE uid = :shipmentUid)
    }
    quit ..DayOf($get(req))
}

/// "Met our need": status of a supply shipment against the date we asked for (the purchase order
/// requested date, see ShipmentRequestedDay): "On time", "Late", "In transit - on track",
/// "In transit - late" (ETA after the requested date). Used by KPI SupplierNeedDateMet.
ClassMethod ShipmentOTDStatus(shipmentUid As %String) As %String
{
    &sql(SELECT actualTimeOfArrival, estimatedTimeOfArrival INTO :ata, :eta FROM SC_Data.SupplyShipment WHERE uid = :shipmentUid)
    quit:SQLCODE'=0 "Unknown"
    quit ..NeedStatus(..DayOf(ata), ..DayOf(eta), ..ShipmentRequestedDay(shipmentUid))
}

/// Pure rule behind ShipmentOTDStatus (day numbers; "" = no date). Compared by day, so a delivery
/// at any time on the requested day is on time.
ClassMethod NeedStatus(ataDay As %Integer, etaDay As %Integer, requestedDay As %Integer) As %String
{
    quit:requestedDay="" "Unknown"
    if ataDay '= "" quit $select(ataDay <= requestedDay: "On time", 1: "Late")
    quit $select((etaDay '= "") && (etaDay > requestedDay): "In transit - late", 1: "In transit - on track")
}

/// The date the supplier promised: the shipment's committed delivery date (day number, "" if none).
ClassMethod ShipmentCommittedDay(shipmentUid As %String) As %Integer
{
    &sql(SELECT committedTimeOfArrival INTO :c FROM SC_Data.SupplyShipment WHERE uid = :shipmentUid)
    quit $select(SQLCODE = 0: ..DayOf($get(c)), 1: "")
}

/// "Kept its promise": status of a supply shipment against the delivery date the supplier committed
/// to: "Kept", "Missed", "In transit - will miss" (ETA after the committed date), "In transit - on track",
/// "No commitment". Used by KPI SupplierOnTimeDelivery.
ClassMethod ShipmentPromiseStatus(shipmentUid As %String) As %String
{
    &sql(SELECT actualTimeOfArrival, estimatedTimeOfArrival, committedTimeOfArrival INTO :ata, :eta, :com FROM SC_Data.SupplyShipment WHERE uid = :shipmentUid)
    quit:SQLCODE'=0 "Unknown"
    quit ..PromiseStatus(..DayOf(ata), ..DayOf(eta), ..DayOf(com))
}

/// Pure rule behind ShipmentPromiseStatus (day numbers; "" = no date), compared by day.
ClassMethod PromiseStatus(ataDay As %Integer, etaDay As %Integer, committedDay As %Integer) As %String
{
    quit:committedDay="" "No commitment"
    if ataDay '= "" quit $select(ataDay <= committedDay: "Kept", 1: "Missed")
    quit $select((etaDay '= "") && (etaDay > committedDay): "In transit - will miss", 1: "In transit - on track")
}

/// Whole days a delivered shipment arrived after the requested date (0 when on time, "" in transit).
ClassMethod ShipmentDaysLate(shipmentUid As %String) As %Integer
{
    &sql(SELECT actualTimeOfArrival INTO :ata FROM SC_Data.SupplyShipment WHERE uid = :shipmentUid)
    quit:(SQLCODE'=0)||(ata="") ""
    set req = ..ShipmentRequestedDay(shipmentUid)
    quit:req="" ""
    set d = ..DayOf(ata) - req
    quit $select(d > 0: d, 1: 0)
}

/// Whole days a delivered shipment arrived after the date the supplier committed to (0 when kept, "" in transit).
ClassMethod ShipmentDaysLateVsCommitted(shipmentUid As %String) As %Integer
{
    &sql(SELECT actualTimeOfArrival, committedTimeOfArrival INTO :ata, :com FROM SC_Data.SupplyShipment WHERE uid = :shipmentUid)
    quit:(SQLCODE'=0)||(ata="")||(com="") ""
    set d = ..DayOf(ata) - ..DayOf(com)
    quit $select(d > 0: d, 1: 0)
}

/// 1 when the shipment missed, or will miss, the date the supplier committed to.
ClassMethod ShipmentMissedPromise(shipmentUid As %String) As %Integer [ CodeMode = expression ]
{
$zconvert(..ShipmentPromiseStatus(shipmentUid), "L") [ "miss"
}

/// Expiry bucket of an inventory lot relative to AsOf:
/// "1 Expired", "2 Too close to ship (<21d)", "3 Pack first (21-45d)", "4 Good (>45d)", "5 No expiry".
ClassMethod ExpiryBucket(expirationDate As %String) As %String
{
    quit:expirationDate="" "5 No expiry"
    set days = ..DayOf(expirationDate) - ##class(CrunchCo.Config).AsOfH()
    set min = ##class(CrunchCo.Config).Get("minShelfDays")
    quit $select(days < 0: "1 Expired", days < min: "2 Too close to ship (<"_min_"d)", days <= 45: "3 Pack first ("_min_"-45d)", 1: "4 Good (>45d)")
}

/// "Not shippable" when the lot is expired or expires within the minimum shelf life, else "Shippable".
ClassMethod Shippability(expirationDate As %String) As %String
{
    quit:expirationDate="" "Shippable"
    set days = ..DayOf(expirationDate) - ##class(CrunchCo.Config).AsOfH()
    quit $select(days < ##class(CrunchCo.Config).Get("minShelfDays"): "Not shippable", 1: "Shippable")
}

/// Late status of a sales order (store order) relative to AsOf:
///  "Late - not shipped": still Open/PartialShip and its committed ship date has passed;
///  "Late - in transit": a shipment on the road with ETA after the committed delivery date;
///  "On track", "Delivered", or "Closed".
ClassMethod SalesOrderLateStatus(orderUid As %String) As %String
{
    &sql(SELECT orderStatus, committedShipDate, committedDeliveryDate INTO :st, :cship, :cdel FROM SC_Data.SalesOrder WHERE uid = :orderUid)
    quit:SQLCODE'=0 "Unknown"
    set asOf = ##class(CrunchCo.Config).AsOfH()
    if ((st = "Open") || (st = "PartialShip")) && (cship '= "") && (..DayOf(cship) < asOf) quit "Late - not shipped"
    // any shipment of this order still in transit with an ETA after the committed delivery date?
    &sql(SELECT COUNT(*) INTO :n FROM SC_Data.SalesShipment s
         WHERE s.status = 'Shipped' AND s.actualTimeOfArrival IS NULL
           AND s.estimatedTimeOfArrival > :cdel
           AND s.uid IN (SELECT DISTINCT salesShipmentId FROM SC_Data.SalesShipmentLine WHERE salesOrderId = :orderUid))
    if (SQLCODE = 0) && (n > 0) && (cdel '= "") quit "Late - in transit"
    quit $case(st, "Closed": "Closed", "FullShip": "Shipped", : "On track")
}

/// Placed date of a sales order (for the revenue time dimension).
ClassMethod OrderPlacedDate(orderUid As %String) As %String
{
    &sql(SELECT orderPlacedDate INTO :d FROM SC_Data.SalesOrder WHERE uid = :orderUid)
    quit $select(SQLCODE = 0: d, 1: "")
}

ClassMethod ShipmentState(actualTimeOfArrival As %String) As %String [ CodeMode = expression ]
{
$select(actualTimeOfArrival '= "": "Delivered", 1: "In transit")
}

/// 1 when the shipment is late or will be late (in transit with ETA after the requested date).
ClassMethod ShipmentIsLate(shipmentUid As %String) As %Integer [ CodeMode = expression ]
{
$zconvert(..ShipmentOTDStatus(shipmentUid), "L") [ "late"
}

/// "Late" when SalesOrderLateStatus is one of the late states, else "Not late".
ClassMethod SalesOrderLateFlag(orderUid As %String) As %String [ CodeMode = expression ]
{
$select($extract(..SalesOrderLateStatus(orderUid), 1, 4) = "Late": "Late", 1: "Not late")
}

/// Horizon of a humidity reading relative to the latest weather fetch:
/// "Next 48h" (fetch time up to 48 h ahead, plus the 6 h before it), "Past", "Later";
/// "Other source" for readings that are not from the source of the latest fetch (demo vs live).
ClassMethod HumidityHorizon(readingTime As %String, source As %String = "") As %String
{
    set lastFetch = $get(^CrunchCo.Humidity("lastFetch")), last = $listget(lastFetch, 1)
    quit:last="" "Past"
    quit:(source '= "")&&(source '= $listget(lastFetch, 2)) "Other source"
    set now = $zdatetimeh($translate(last, "T", " ")_":00", 3), t = $zdatetimeh(readingTime, 3)
    set hours = (($piece(t, ",") - $piece(now, ",")) * 86400 + $piece(t, ",", 2) - $piece(now, ",", 2)) / 3600
    quit $select(hours < -6: "Past", hours <= ##class(CrunchCo.Config).Get("humidityHorizonHours"): "Next 48h", 1: "Later")
}

/// Band of an estimated dock-zone RH value.
ClassMethod HumidityBand(dockRH As %Numeric) As %String
{
    set t = ##class(CrunchCo.Config).Get("humidityThreshold"), s = ##class(CrunchCo.Config).Get("humiditySevere")
    quit $select(dockRH >= s: "3 Very damp (>="_s_"%)", dockRH >= t: "2 Damp ("_t_"-"_(s-1)_"%)", 1: "1 OK (<"_t_"%)")
}

/// Ens.Util.Log type -> label (2 Error, 3 Warning, 6 Alert).
ClassMethod LogSeverity(type As %Integer) As %String
{
    quit $case(+type, 2: "Error", 3: "Warning", 6: "Alert", 1: "Assert", 4: "Info", 5: "Trace", : "Other")
}

/// Age of a log entry (TimeLogged is UTC) relative to now: "Last 24 h" or "1-7 days ago".
ClassMethod LogAge(timeLoggedUTC As %String) As %String
{
    quit:timeLoggedUTC="" "1-7 days ago"
    set t = $zdatetimeh($extract(timeLoggedUTC, 1, 19), 3, , , , , , , , ""), now = $ztimestamp
    quit:t="" "1-7 days ago"
    set secs = ($piece(now, ",") - $piece(t, ",")) * 86400 + ($piece(now, ",", 2) \ 1) - $piece(t, ",", 2)
    quit $select(secs <= 86400: "Last 24 h", 1: "1-7 days ago")
}

/// Groups error messages that differ only in numbers, ids, quoted values or object references:
/// "ERROR #5002: ... <INVALID OREF>Fetch+3^X.1 ... id 1234" and "... id 1235" get one signature.
ClassMethod ErrorSignature(text As %String) As %String [ Language = python ]
{
import re
t = (text or "").strip()
if not t:
    return "(no text)"
t = t[:2000]
t = re.sub(r"'[^']*'|\"[^\"]*\"", "'...'", t)                      # quoted values
t = re.sub(r"\b[0-9a-fA-F]{8}-[0-9a-fA-F-]{27,}\b", "<id>", t)      # GUIDs
t = re.sub(r"\b(?=[0-9a-fA-F]*\d)[0-9a-fA-F]{12,}\b", "<id>", t)   # long hex ids
t = re.sub(r"(?<!#)\b\d+(\.\d+)?\b", "#", t)                       # numbers, but keep ERROR #5002
t = re.sub(r"\s+", " ", t).strip()
return t[:120]
}

/// Rebuild the integration-events cube at most once a minute (it reads the live event log).
ClassMethod RefreshIntegrationCube(force As %Boolean = 0) As %Status
{
    set last = $get(^CrunchCo.Health("cubeBuilt"))
    if 'force && (last '= "") && ($zhorolog - last < 60) && (last <= $zhorolog) quit $$$OK
    set ^CrunchCo.Health("cubeBuilt") = $zhorolog
    quit ##class(%DeepSee.Utils).%BuildCube("CrunchCoIntegrationEvents", 0, 0)
}

}
