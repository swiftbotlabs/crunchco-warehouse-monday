/// Shortage outlook: which OPEN store orders can't be filled from stock on hand, and the inbound truck
/// each is waiting on. This is the late-truck "what-if" tied to real orders: it projects every open sales
/// order's part demand (through the BOM) against shippable stock on hand plus the supply shipments still in
/// transit, so Sam can see which SKUs and stores go short, by when, and whether the stock they need is on a
/// truck that is already late.
///
/// All data is live SCO data (nothing invented):
///   demand   = open SalesOrder (Open/PartialShip) lines x BOM quantity   (salesOrders / salesOrderLines / BOM)
///   on hand  = shippable ProductInventory at the warehouse (expiry on/after the ship cutoff, same rule the
///              dashboard's "shippable" uses, CrunchCo.API.Monday.Inventory)
///   inbound  = SupplyShipment still in transit (actualTimeOfArrival IS NULL), units from SupplyShipmentLine
///   late     = the same rules the SCO KPIs use (CrunchCo.BI.Util): a truck is "past its ETA" when its ETA
///              is before the as-of day, "late vs the date we needed" when ETA is after the PO requested date
///              (SCO issue KPI InboundShipmentsLate), "will miss its promise" when ETA is after the committed
///              date (cube status In transit - will miss).
///
/// Allocation rule (stated so a sceptic can reproduce it): for each part, stock on hand covers the open orders
/// in committed-ship-date order (most overdue first); orders past that are covered, in turn, by the inbound
/// trucks in ETA order. An order "waits on inbound" when any part it needs is not covered by stock on hand.
Class CrunchCo.API.Outlook [ Abstract ]
{

/// The whole outlook as one object: summary, the short SKUs (ranked) and the at-risk open orders (ranked).
/// maxOrders caps the per-order list in the response (the summary counts are over all of them).
ClassMethod Build(maxOrders As %Integer = 25) As %DynamicObject
{
    set asOfH = ##class(CrunchCo.Config).AsOfH(), asOf = $zdate(asOfH, 3)
    set wh = ##class(CrunchCo.Config).Get("warehouse"), cutoff = ##class(CrunchCo.Config).ShipCutoff()

    // ---- on-hand shippable per part (same rule as Monday.Inventory "shippable") ----
    kill onHand
    set rs = ##class(%SQL.Statement).%ExecDirect(, "SELECT productId, SUM(quantity) AS u FROM SC_Data.ProductInventory WHERE siteLocationId = ? AND quantity > 0 AND (expirationDate >= ? OR expirationDate IS NULL) GROUP BY productId", wh, cutoff)
    while rs.%Next() { set onHand(rs.productId) = +rs.u }

    // ---- open-order demand per (part, order), and per-order facts ----
    kill dem, demTot, ord
    set rs = ##class(%SQL.Statement).%ExecDirect(, "SELECT b.itemId AS part, so.uid AS ord, so.committedShipDate AS due, SUM(sol.quantity * b.quantity) AS need FROM SC_Data.SalesOrderLine sol JOIN SC_Data.SalesOrder so ON so.uid = sol.salesOrderId JOIN SC_Data.BOM b ON b.productId = sol.productId AND (b.isAlternate IS NULL OR b.isAlternate = 0) WHERE so.orderStatus IN ('Open','PartialShip') GROUP BY b.itemId, so.uid")
    while rs.%Next() {
        set part = rs.part, oUid = rs.ord, need = +rs.need
        continue:'need
        set dueDay = ##class(CrunchCo.BI.Util).DayOf(rs.due)
        set:dueDay="" dueDay = asOfH
        // sortable by (dueDay, order): overdue orders first, then by date
        set dem(part, dueDay, oUid) = need
        set demTot(part) = $get(demTot(part)) + need
    }
    set rs = ##class(%SQL.Statement).%ExecDirect(, "SELECT so.uid AS ord, so.customerId AS cust, c.name AS store, so.committedShipDate AS due, so.orderValue AS val, SUM(sol.quantity) AS baskets FROM SC_Data.SalesOrder so LEFT JOIN SC_Data.Customer c ON c.uid = so.customerId JOIN SC_Data.SalesOrderLine sol ON sol.salesOrderId = so.uid WHERE so.orderStatus IN ('Open','PartialShip') GROUP BY so.uid, so.customerId, c.name, so.committedShipDate, so.orderValue")
    while rs.%Next() {
        set ord(rs.ord, "store") = $select(rs.store '= "": rs.store, rs.cust '= "": rs.cust, 1: rs.ord)
        set ord(rs.ord, "due") = $extract(rs.due, 1, 10)
        set ord(rs.ord, "val") = +rs.val, ord(rs.ord, "baskets") = +rs.baskets
    }

    // ---- inbound trucks per part, ordered by ETA, with their late status ----
    kill truck, tmeta, tn
    // No GROUP BY: grouping on the uid field returns its SQLUPPER-collated (upper-cased) value, so we would emit a
    // shipment id that differs from the stored one. We read the raw lines and sum per (part, shipment) in ObjectScript.
    set rs = ##class(%SQL.Statement).%ExecDirect(, "SELECT l.productId AS part, s.uid AS shp, s.estimatedTimeOfArrival AS eta, l.quantityShipped AS units FROM SC_Data.SupplyShipmentLine l JOIN SC_Data.SupplyShipment s ON s.uid = l.supplyShipmentId WHERE s.actualTimeOfArrival IS NULL")
    while rs.%Next() {
        set part = rs.%Get("part"), shp = rs.%Get("shp"), etaDay = ##class(CrunchCo.BI.Util).DayOf(rs.%Get("eta")), units = +rs.%Get("units")
        continue:'units
        set:etaDay="" etaDay = asOfH + 999
        // key by (etaDay, shipment) so $order walks trucks in ETA order; sum lines of the same part on one shipment
        set tbyeta(part, etaDay, shp) = $get(tbyeta(part, etaDay, shp)) + units
        if '$data(tmeta(shp)) do ..TruckMeta(shp, asOfH, .tmeta)
    }
    // flatten each part's trucks into an ordered list truck(part, seq) = $lb(etaDay, shp, units)
    set part = "" for { set part = $order(tbyeta(part)) quit:part=""
        set seq = 0, ed = "" for { set ed = $order(tbyeta(part, ed)) quit:ed=""
            set sp = "" for { set sp = $order(tbyeta(part, ed, sp), 1, u) quit:sp=""
                set seq = seq + 1, truck(part, seq) = $listbuild(ed, sp, u) } }
        set tn(part) = seq }

    // ---- allocate on-hand then trucks (ETA order) to orders (committed-ship order) ----
    kill waits, skuW
    set part = "" for { set part = $order(dem(part)) quit:part=""
        set bal = +$get(onHand(part)), seq = 0, tLeft = 0, curTruck = ""
        set dd = "" for { set dd = $order(dem(part, dd)) quit:dd=""
            set oUid = "" for { set oUid = $order(dem(part, dd, oUid), 1, need) quit:oUid=""
                set remaining = need, fromInbound = 0, cover = ""
                if bal > 0 { set take = $select(bal >= remaining: remaining, 1: bal), bal = bal - take, remaining = remaining - take }
                while remaining > 0 {
                    if tLeft <= 0 {
                        set seq = seq + 1
                        quit:seq>+$get(tn(part))   // no more inbound supply for this part
                        set curTruck = $list(truck(part, seq), 2), tLeft = $list(truck(part, seq), 3)
                    }
                    set take = $select(tLeft >= remaining: remaining, 1: tLeft)
                    set tLeft = tLeft - take, remaining = remaining - take, fromInbound = fromInbound + take, cover = curTruck
                }
                if fromInbound > 0 {
                    // this order waits on inbound for this part; "cover" is the truck that supplies its last units
                    set waits(oUid, part) = $listbuild(fromInbound, cover)
                    set skuW(part, "orders") = $get(skuW(part, "orders")) + 1
                    set skuW(part, "units") = $get(skuW(part, "units")) + fromInbound
                    set:'$data(skuW(part, "first")) skuW(part, "first") = dd
                    set skuW(part, "stores", $select($get(ord(oUid, "store"))'="": ord(oUid, "store"), 1: oUid)) = ""
                }
            }
        }
    }

    // ---- build the response ----
    set out = {"asOf":(asOf), "generated":($zdatetime($ztimestamp, 3)_"Z"),
        "note":"Open store orders projected against stock on hand plus inbound shipments, all live SCO data. An order waits on inbound when a part it needs is not covered by shippable stock on hand; the covering truck is shown with its ETA and late status.",
        "summary":{}, "skus":[], "orders":[]}

    // SKUs (short parts), ranked by units waiting on inbound (desc), then first-short day
    kill order
    set part = "" for { set part = $order(skuW(part)) quit:part=""
        set order(-(+$get(skuW(part, "units"))), +$get(skuW(part, "first")), part) = "" }
    set k1 = "" for { set k1 = $order(order(k1)) quit:k1=""
        set k2 = "" for { set k2 = $order(order(k1, k2)) quit:k2=""
            set part = "" for { set part = $order(order(k1, k2, part)) quit:part=""
                do out.skus.%Push(..Sku(part, asOfH, .onHand, .demTot, .skuW, .truck, .tn, .tmeta)) } } }

    // orders, ranked by committed-ship day (asc) then value (desc)
    kill orderK
    set oUid = "" for { set oUid = $order(waits(oUid)) quit:oUid=""
        set dd = ##class(CrunchCo.BI.Util).DayOf($get(ord(oUid, "due")))
        set:dd="" dd = asOfH
        set orderK(dd, -(+$get(ord(oUid, "val"))), oUid) = "" }
    set totOrders = 0, totBaskets = 0, totVal = 0, shown = 0
    kill storeSet
    set d1 = "" for { set d1 = $order(orderK(d1)) quit:d1=""
        set d2 = "" for { set d2 = $order(orderK(d1, d2)) quit:d2=""
            set oUid = "" for { set oUid = $order(orderK(d1, d2, oUid)) quit:oUid=""
                set totOrders = totOrders + 1, totBaskets = totBaskets + (+$get(ord(oUid, "baskets"))), totVal = totVal + (+$get(ord(oUid, "val")))
                set storeSet($select($get(ord(oUid, "store"))'="": ord(oUid, "store"), 1: oUid)) = ""
                if shown < maxOrders { do out.orders.%Push(..Order(oUid, asOf, .ord, .waits, .tmeta))  set shown = shown + 1 }
            } } }

    // summary
    set skus = 0, p = "" for { set p = $order(skuW(p)) quit:p=""  set skus = skus + 1 }
    set stores = 0, s = "" for { set s = $order(storeSet(s)) quit:s=""  set stores = stores + 1 }
    // distinct in-transit trucks carrying a short part that are past their ETA / late vs our need date
    kill tShort
    set p = "" for { set p = $order(skuW(p)) quit:p=""
        for i=1:1:+$get(tn(p)) { set sp = $list(truck(p, i), 2), tShort(sp) = "" } }
    set overdueTrucks = 0, lateNeedTrucks = 0, sp = "" for { set sp = $order(tShort(sp)) quit:sp=""
        set:$listget(tmeta(sp), 2) overdueTrucks = overdueTrucks + 1
        set:$listget(tmeta(sp), 3) lateNeedTrucks = lateNeedTrucks + 1 }
    set firstShort = "", p = "" for { set p = $order(skuW(p)) quit:p=""  set f = +$get(skuW(p, "first"))  set:(f'="")&&((firstShort="")||(f<firstShort)) firstShort = f }
    set out.summary = {"ordersWaiting":(totOrders), "baskets":(totBaskets), "value":(+$fnumber(totVal, "", 0)),
        "stores":(stores), "skus":(skus), "inTransitTrucks":(..InTransitCount()), "overdueTrucks":(..OverdueCount(asOfH)),
        "overdueTrucksForShortParts":(overdueTrucks), "lateVsNeedTrucksForShortParts":(lateNeedTrucks),
        "firstShortDate":($select(firstShort="": "", 1: $zdate(firstShort, 3))), "ordersShown":(shown)}
    quit out
}

/// One short-SKU row.
ClassMethod Sku(part As %String, asOfH As %Integer, ByRef onHand, ByRef demTot, ByRef skuW, ByRef truck, ByRef tn, ByRef tmeta) As %DynamicObject
{
    set o = {"part":(part), "name":(##class(CrunchCo.BI.Util).ProductName(part)),
        "onHand":(+$get(onHand(part))), "openOrderDemand":(+$get(demTot(part))),
        "ordersWaiting":(+$get(skuW(part, "orders"))), "unitsFromInbound":(+$get(skuW(part, "units"))),
        "firstShortDate":($select($get(skuW(part, "first"))="": "", 1: $zdate(+skuW(part, "first"), 3))),
        "stores":[], "inboundTrucks":[]}
    set s = "" for { set s = $order(skuW(part, "stores", s)) quit:s=""  do o.stores.%Push(s) }
    for i=1:1:+$get(tn(part)) {
        set shp = $list(truck(part, i), 2), units = $list(truck(part, i), 3), m = $get(tmeta(shp))
        do o.inboundTrucks.%Push({"shipment":(shp), "units":(+units), "eta":($listget(m, 1)), "status":($listget(m, 4)),
            "late":($select($listget(m, 2)||$listget(m, 3)||$listget(m, 5): 1, 1: 0))})
    }
    quit o
}

/// One at-risk open order.
ClassMethod Order(oUid As %String, asOf As %String, ByRef ord, ByRef waits, ByRef tmeta) As %DynamicObject
{
    set due = $get(ord(oUid, "due"))
    set o = {"order":(oUid), "store":($get(ord(oUid, "store"))), "committedShip":(due),
        "overdue":($select((due '= "") && (asOf ] due): 1, 1: 0)),
        "baskets":(+$get(ord(oUid, "baskets"))), "value":(+$get(ord(oUid, "val"))),
        "onLateTruck":(0), "shortParts":[]}
    set p = "" for { set p = $order(waits(oUid, p), 1, info) quit:p=""
        set cover = $listget(info, 2), m = $get(tmeta(cover))
        set late = $select($listget(m, 2)||$listget(m, 3)||$listget(m, 5): 1, 1: 0)
        set:late o.onLateTruck = 1
        do o.shortParts.%Push({"part":(p), "name":(##class(CrunchCo.BI.Util).ProductName(p)),
            "unitsFromInbound":(+$listget(info, 1)), "waitingOnTruck":(cover),
            "truckEta":($listget(m, 1)), "truckStatus":($listget(m, 4))})
    }
    quit o
}

/// tmeta(shp) = $lb(etaDate, overdue?, lateVsNeed?, statusLabel, willMiss?) for one in-transit shipment.
ClassMethod TruckMeta(shp As %String, asOfH As %Integer, ByRef tmeta)
{
    &sql(SELECT estimatedTimeOfArrival INTO :eta FROM SC_Data.SupplyShipment WHERE uid = :shp)
    set etaDay = ##class(CrunchCo.BI.Util).DayOf($get(eta))
    set overdue = (etaDay '= "") && (etaDay < asOfH)
    set need = ##class(CrunchCo.BI.Util).ShipmentOTDStatus(shp) = "In transit - late"
    set miss = ##class(CrunchCo.BI.Util).ShipmentPromiseStatus(shp) = "In transit - will miss"
    set label = $select(overdue: "past its ETA ("_##class(CrunchCo.API.Monday).D($extract($get(eta), 1, 10))_")",
        need: "late vs the date we needed", miss: "will miss the supplier's promise", 1: "on track, ETA "_##class(CrunchCo.API.Monday).D($extract($get(eta), 1, 10)))
    set tmeta(shp) = $listbuild($extract($get(eta), 1, 10), +overdue, +need, label, +miss)
}

/// In-transit supply shipments (count), for the summary.
ClassMethod InTransitCount() As %Integer
{
    &sql(SELECT COUNT(*) INTO :n FROM SC_Data.SupplyShipment WHERE actualTimeOfArrival IS NULL)
    quit +$get(n)
}

/// In-transit supply shipments whose ETA is already before the as-of day ("past their ETA"), for the summary.
ClassMethod OverdueCount(asOfH As %Integer) As %Integer
{
    set asOf = $zdate(asOfH, 3)
    &sql(SELECT COUNT(*) INTO :n FROM SC_Data.SupplyShipment WHERE actualTimeOfArrival IS NULL AND estimatedTimeOfArrival < :asOf)
    quit +$get(n)
}

}
