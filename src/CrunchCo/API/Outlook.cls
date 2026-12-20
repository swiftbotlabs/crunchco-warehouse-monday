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
    kill waits, skuW, waitsP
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
                    set waitsP(part, dd, oUid) = $listbuild(fromInbound, cover)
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

    // OptionAt (tests) reads the allocation back
    if $get(%CrunchCoOptionWant) { kill %CrunchCoOptionState  merge %CrunchCoOptionState("waitsP") = waitsP, %CrunchCoOptionState("tmeta") = tmeta, %CrunchCoOptionState("ord") = ord }
    // supplier history for the options (lead times, carriers, promise-keeping), read once
    kill hist
    do ..SupplierHistory(.hist)

    // SKUs (short parts), ranked by units waiting on inbound (desc), then first-short day
    kill order
    set part = "" for { set part = $order(skuW(part)) quit:part=""
        set order(-(+$get(skuW(part, "units"))), +$get(skuW(part, "first")), part) = "" }
    set k1 = "" for { set k1 = $order(order(k1)) quit:k1=""
        set k2 = "" for { set k2 = $order(order(k1, k2)) quit:k2=""
            set part = "" for { set part = $order(order(k1, k2, part)) quit:part=""
                set row = ..Sku(part, asOfH, .onHand, .demTot, .skuW, .truck, .tn, .tmeta)
                set row.options = ..Options(part, asOfH, .waitsP, .tmeta, .ord, .skuW, .hist)
                do out.skus.%Push(row) } } }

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
    // the plan: each SKU's recommended option, added up
    set plan = {"whatIfDelayDays":(..#WHATIFDELAY), "spendUsd":0, "rows":0, "savable":0, "onTimeBestCase":0, "onTimeIfLate":0, "onTimeIfLateWaitOnly":0, "steps":[]}
    set it = out.skus.%GetIterator()
    while it.%GetNext(, .k) {
        set op = k.options, rec = "", w = ""
        set it2 = op.list.%GetIterator()
        while it2.%GetNext(, .x) { set:x.kind=op.recommended rec = x  set:x.kind="wait" w = x }
        continue:'$isobject(rec)
        set plan.spendUsd = plan.spendUsd + $select(rec.extraSpendUsd="": 0, 1: rec.extraSpendUsd)
        set plan.rows = plan.rows + rec.orders, plan.savable = plan.savable + rec.savable
        set plan.onTimeBestCase = plan.onTimeBestCase + rec.onTimeBestCase, plan.onTimeIfLate = plan.onTimeIfLate + rec.onTimeIfLate
        set plan.onTimeIfLateWaitOnly = plan.onTimeIfLateWaitOnly + w.onTimeIfLate
        do plan.steps.%Push({"part":(k.part), "name":(k.name), "kind":(rec.kind), "label":(rec.label), "arrives":(rec.arrives), "extraSpendUsd":(rec.extraSpendUsd)})
    }
    set plan.spendUsd = +$fnumber(plan.spendUsd, "", 2)
    set out.plan = plan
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

/// tmeta(shp) = $lb(etaDate, overdue?, lateVsNeed?, statusLabel, willMiss?, supplierId) for one in-transit shipment.
ClassMethod TruckMeta(shp As %String, asOfH As %Integer, ByRef tmeta)
{
    &sql(SELECT estimatedTimeOfArrival, supplierId INTO :eta, :sup FROM SC_Data.SupplyShipment WHERE uid = :shp)
    set etaDay = ##class(CrunchCo.BI.Util).DayOf($get(eta))
    set overdue = (etaDay '= "") && (etaDay < asOfH)
    set need = ##class(CrunchCo.BI.Util).ShipmentOTDStatus(shp) = "In transit - late"
    set miss = ##class(CrunchCo.BI.Util).ShipmentPromiseStatus(shp) = "In transit - will miss"
    set label = $select(overdue: "past its ETA ("_##class(CrunchCo.API.Monday).D($extract($get(eta), 1, 10))_")",
        need: "late vs the date we needed", miss: "will miss the supplier's promise", 1: "on track, ETA "_##class(CrunchCo.API.Monday).D($extract($get(eta), 1, 10)))
    set tmeta(shp) = $listbuild($extract($get(eta), 1, 10), +overdue, +need, label, +miss, $get(sup))
}

/// What-if used to compare the options: the trucks already past their ETA take this many more days.
Parameter WHATIFDELAY = 3;

/// Three ways to get one short SKU's missing units, each with the date the stock is here, the extra money it
/// commits and how many of the waiting orders still ship by their committed ship date, in the best case (every
/// truck past its ETA arrives tomorrow) and in the what-if (those trucks take WHATIFDELAY more days):
///   wait      the trucks already on the road; $0 extra.
///   reorder   order the shortfall now from the supplier that keeps its delivery promises best (dashboard KPI),
///             other than the supplier of the late load; here after that supplier's median order-to-arrival
///             time over its delivered shipments; cost = units x the dataset's purchase price.
///   rush      ask the late load's supplier to send the shortfall again in a hurry: here after the time its
///             fastest quarter of past orders took (25th percentile of order-to-arrival); same goods cost, and
///             the dataset has no freight cost (shippingCost is 0 on every supply shipment), so a rush premium
///             is a quote to get.
/// Rule: recommend the option that keeps the most orders on time in the what-if; on a tie, the one that commits
/// the least money; on a tie again, the earliest. Orders whose committed ship date has already passed are late
/// in every option and are counted apart. With reorder or rush, the trucks on the road still come too: each order
/// gets the earlier of the two. breakEvenDelayDays = how many more days the late trucks must take before the
/// option keeps more orders on time than waiting ("" = not within 21 days).
ClassMethod Options(part As %String, asOfH As %Integer, ByRef waitsP, ByRef tmeta, ByRef ord, ByRef skuW, ByRef hist) As %DynamicObject
{
    set units = +$get(skuW(part, "units")), buy = ((units + 9) \ 10) * 10
    set unit = ##class(CrunchCo.BI.Util).UnitCost(part), cost = +$fnumber(buy * unit, "", 2)
    // the supplier with most units on this part's covering trucks that are past their ETA
    kill lateSup
    set dd = "" for { set dd = $order(waitsP(part, dd)) quit:dd=""
        set o = "" for { set o = $order(waitsP(part, dd, o), 1, info) quit:o=""
            set m = $get(tmeta($listget(info, 2)))
            set:$listget(m, 2) lateSup($listget(m, 6)) = $get(lateSup($listget(m, 6))) + $listget(info, 1) } }
    set mainLate = "", best = 0, sp = "" for { set sp = $order(lateSup(sp), 1, u) quit:sp=""  if u > best set best = u, mainLate = sp }
    // reorder: best promise-keeper other than the late load's supplier
    set alt = "", altKept = -1, sp = "" for { set sp = $order(hist(sp)) quit:sp=""
        continue:sp=mainLate
        continue:'$data(hist(sp, "leadMed"))
        if +$get(hist(sp, "kept")) > altKept set alt = sp, altKept = +$get(hist(sp, "kept")) }
    set out = {"part":(part), "shortfallUnits":(units), "whatIfDelayDays":(..#WHATIFDELAY), "lateSupplier":($get(hist(mainLate, "name"), mainLate)), "list":[]}
    kill alts
    set wait = ..Eval(part, "", ..#WHATIFDELAY, asOfH, .waitsP, .tmeta, .ord)
    do wait.%Set("kind", "wait"), wait.%Set("label", "Wait for the trucks on the road"), wait.%Set("supplier", out.lateSupplier)
    do wait.%Set("arrives", ""), wait.%Set("arrivesNote", "late trucks: tomorrow at best, or "_..#WHATIFDELAY_" days later")
    do wait.%Set("units", 0), wait.%Set("extraSpendUsd", 0, "number"), wait.%Set("spendNote", "nothing extra")
    do wait.%Set("breakEvenDelayDays", "")
    do out.list.%Push(wait)
    if alt '= "" {
        set day = asOfH + hist(alt, "leadMed")
        set r = ..Eval(part, day, ..#WHATIFDELAY, asOfH, .waitsP, .tmeta, .ord)
        do r.%Set("kind", "reorder"), r.%Set("label", "Order "_buy_" now from "_hist(alt, "name")), r.%Set("supplier", hist(alt, "name"))
        do r.%Set("arrives", $zdate(day, 3)), r.%Set("arrivesNote", "median "_hist(alt, "leadMed")_" days from order to dock over "_hist(alt, "n")_" shipments; keeps "_$fnumber(altKept, "", 1)_"% of its promises")
        do r.%Set("units", buy), r.%Set("extraSpendUsd", cost, "number"), r.%Set("spendNote", buy_" x $"_$fnumber(unit, ",", 2)_"; the late trucks still come")
        do r.%Set("breakEvenDelayDays", ..BreakEven(part, day, asOfH, .waitsP, .tmeta, .ord))
        do out.list.%Push(r)
    }
    if (mainLate '= "") && $data(hist(mainLate, "leadP25")) {
        set day = asOfH + hist(mainLate, "leadP25")
        set r = ..Eval(part, day, ..#WHATIFDELAY, asOfH, .waitsP, .tmeta, .ord)
        do r.%Set("kind", "rush"), r.%Set("label", "Ask "_hist(mainLate, "name")_" to rush "_buy_" more"), r.%Set("supplier", hist(mainLate, "name"))
        do r.%Set("arrives", $zdate(day, 3)), r.%Set("arrivesNote", "its fastest quarter of past orders took "_hist(mainLate, "leadP25")_" days")
        do r.%Set("units", buy), r.%Set("extraSpendUsd", cost, "number"), r.%Set("spendNote", buy_" x $"_$fnumber(unit, ",", 2)_" + rush freight to quote (no freight costs in the data)")
        do r.%Set("breakEvenDelayDays", ..BreakEven(part, day, asOfH, .waitsP, .tmeta, .ord))
        do out.list.%Push(r)
    }
    // recommendation
    set rec = "", it = out.list.%GetIterator()
    while it.%GetNext(, .x) {
        if '$isobject(rec) { set rec = x  continue }
        if x.onTimeIfLate > rec.onTimeIfLate { set rec = x  continue }
        continue:x.onTimeIfLate<rec.onTimeIfLate
        if x.extraSpendUsd < rec.extraSpendUsd { set rec = x  continue }
        continue:x.extraSpendUsd>rec.extraSpendUsd
        if (x.arrives '= "") && (rec.arrives '= "") && ($zdateh(x.arrives, 3) < $zdateh(rec.arrives, 3)) set rec = x
    }
    set out.recommended = rec.kind
    set out.rule = "Most orders on time if the trucks past their ETA take "_..#WHATIFDELAY_" more days; then least money; then earliest."
    // one line a buyer can act on
    set why = ""
    if rec.kind = "wait" {
        set sup = out.lateSupplier, sup = $select($extract(sup, *) = ".": $extract(sup, 1, *-1), 1: sup)
        if wait.onTimeIfLate = wait.savable {
            set why = "Every order that can still ship on time does, even if the late trucks take "_..#WHATIFDELAY_" more days: spend nothing."
        } else {
            set why = "No other option keeps more orders on time, even if the late trucks take "_..#WHATIFDELAY_" more days, so spend nothing and chase "_sup_"." }
        set be = "", it = out.list.%GetIterator()
        while it.%GetNext(, .x) {
            continue:x.breakEvenDelayDays=""
            if '$isobject(be) { set be = x  continue }
            if (x.breakEvenDelayDays < be.breakEvenDelayDays) || ((x.breakEvenDelayDays = be.breakEvenDelayDays) && ($zdateh(x.arrives, 3) < $zdateh(be.arrives, 3))) set be = x }
        set:$isobject(be) why = why_" Switch to """_be.label_""" if they slip "_be.breakEvenDelayDays_" days or more."
    } else {
        set why = rec.label_" keeps "_(rec.onTimeIfLate - wait.onTimeIfLate)_" more orders on time than waiting if the late trucks take "_..#WHATIFDELAY_" more days, for $"_$fnumber(rec.extraSpendUsd, ",", 2)_" of stock."
    }
    set:wait.alreadyLate why = why_" "_wait.alreadyLate_$select(wait.alreadyLate = 1: " order is", 1: " orders are")_" already past the ship date in every option: tell those stores."
    set out.why = why
    // sensitivity: orders on time per option as the late trucks take 0..7 more days
    set out.curve = []
    for d = 0:1:7 {
        set pt = {"delayDays":(d)}, it = out.list.%GetIterator()
        while it.%GetNext(, .x) { do pt.%Set(x.kind, ..Eval(part, $select(x.arrives = "": "", 1: $zdateh(x.arrives, 3)), d, asOfH, .waitsP, .tmeta, .ord).onTimeIfLate, "number") }
        do out.curve.%Push(pt)
    }
    quit out
}

/// For tests and scripts: orders of one short part on time if extra stock arrives on altDay ("" = none) and the
/// trucks past their ETA take delay more days, on the live data.
ClassMethod OptionAt(part As %String, altDay As %String, delay As %Integer) As %Integer
{
    new %CrunchCoOptionWant
    set %CrunchCoOptionWant = 1, m = ..Build(0)
    quit:'$data(%CrunchCoOptionState) ""
    merge waitsP = %CrunchCoOptionState("waitsP"), tmeta = %CrunchCoOptionState("tmeta"), ord = %CrunchCoOptionState("ord")
    kill %CrunchCoOptionState
    quit ..Eval(part, altDay, delay, ##class(CrunchCo.Config).AsOfH(), .waitsP, .tmeta, .ord).onTimeIfLate
}

/// Smallest extra delay (days) of the trucks past their ETA at which stock arriving on altDay keeps more orders
/// on time than waiting; "" if none within 21 days.
ClassMethod BreakEven(part As %String, altDay As %Integer, asOfH As %Integer, ByRef waitsP, ByRef tmeta, ByRef ord) As %String
{
    for d = 0:1:21 {
        set w = ..Eval(part, "", d, asOfH, .waitsP, .tmeta, .ord), a = ..Eval(part, altDay, d, asOfH, .waitsP, .tmeta, .ord)
        quit:a.onTimeIfLate>w.onTimeIfLate
    }
    quit $select(a.onTimeIfLate > w.onTimeIfLate: d, 1: "")
}

/// Counts for one option: altDay = the day extra stock arrives ("" = none). An order is on time when its stock
/// is here on or before its committed ship day. Trucks still before their ETA arrive at their ETA; trucks past
/// their ETA arrive tomorrow (best case) or "delay" days after that (what-if).
ClassMethod Eval(part As %String, altDay As %String, delay As %Integer, asOfH As %Integer, ByRef waitsP, ByRef tmeta, ByRef ord) As %DynamicObject
{
    set n = 0, already = 0, savable = 0, okBest = 0, okLate = 0, lateVal = 0, lateValIf = 0
    set dd = "" for { set dd = $order(waitsP(part, dd)) quit:dd=""
        set o = "" for { set o = $order(waitsP(part, dd, o), 1, info) quit:o=""
            set n = n + 1
            if dd < asOfH { set already = already + 1  continue }
            set savable = savable + 1
            set m = $get(tmeta($listget(info, 2))), eta = ##class(CrunchCo.BI.Util).DayOf($listget(m, 1))
            set best = $select(eta = "": asOfH + 999, eta >= asOfH: eta, 1: asOfH + 1)
            set late = $select((eta '= "") && (eta < asOfH): asOfH + 1 + delay, 1: best)
            if altDay '= "" { set:altDay<best best = altDay  set:altDay<late late = altDay }
            if best <= dd { set okBest = okBest + 1 } else { set lateVal = lateVal + $get(ord(o, "val")) }
            if late <= dd { set okLate = okLate + 1 } else { set lateValIf = lateValIf + $get(ord(o, "val")) }
        } }
    quit {"orders":(n), "alreadyLate":(already), "savable":(savable), "onTimeBestCase":(okBest), "onTimeIfLate":(okLate),
          "lateValueBestCase":(+$fnumber(lateVal, "", 0)), "lateValueIfLate":(+$fnumber(lateValIf, "", 0))}
}

/// Per supplier, from its delivered supply shipments and their purchase orders: hist(sid, "name"),
/// "n" delivered shipments, "leadMed" and "leadP25" = median and 25th-percentile order-to-arrival time (days,
/// rounded up), "kept" = the dashboard's kept-its-promise percentage (KPI SupplierOnTimeDelivery by supplier).
ClassMethod SupplierHistory(ByRef hist)
{
    kill hist
    set rs = ##class(%SQL.Statement).%ExecDirect(, "SELECT uid, name FROM SC_Data.Supplier")
    while rs.%Next() { set hist(rs.uid, "name") = rs.name, byName(rs.name) = rs.uid }
    // one row per shipment line; each shipment counted once (its first line's purchase order)
    set rs = ##class(%SQL.Statement).%ExecDirect(, "SELECT s.uid AS shp, s.supplierId AS sup, DATEDIFF('hh', po.orderPlacedDate, s.actualTimeOfArrival) AS leadH FROM SC_Data.SupplyShipment s JOIN SC_Data.SupplyShipmentLine l ON l.supplyShipmentId = s.uid JOIN SC_Data.PurchaseOrder po ON po.uid = l.purchaseOrderId WHERE s.actualTimeOfArrival IS NOT NULL")
    while rs.%Next() {
        set shp = rs.%Get("shp")
        continue:$data(seen(shp))
        set seen(shp) = "", sp = rs.%Get("sup"), h = rs.%Get("leadH")
        continue:(sp="")||(h="")||(h<0)
        set a(sp) = $get(a(sp)) + 1, a(sp, h) = $get(a(sp, h)) + 1
    }
    set sp = "" for { set sp = $order(a(sp)) quit:sp=""
        set n = a(sp), hist(sp, "n") = n
        set hist(sp, "leadMed") = ..CeilDays(..Quantile(.a, sp, n, 0.5))
        set hist(sp, "leadP25") = ..CeilDays(..Quantile(.a, sp, n, 0.25))
    }
    set sups = ##class(CrunchCo.API.Monday).Suppliers(), it = sups.%GetIterator()
    while it.%GetNext(, .s) { set sid = $get(byName(s.supplier))  set:sid'="" hist(sid, "kept") = s.keptPct1 }
}

/// Lower quantile q of the counts a(sp, value) = count (n values in all).
ClassMethod Quantile(ByRef a, sp As %String, n As %Integer, q As %Numeric) As %Numeric
{
    set need = q * n, need = $select(need \ 1 = need: need, 1: need \ 1 + 1)
    set:need<1 need = 1
    set c = 0, v = "" for { set v = $order(a(sp, v), 1, k) quit:v=""  set c = c + k  quit:c>=need }
    quit v
}

ClassMethod CeilDays(hours As %Numeric) As %Integer
{
    set d = hours / 24
    quit $select(d \ 1 = d: d, 1: d \ 1 + 1)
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
