/// What waiting costs, for every "Do this first" entry: units at risk, money at risk and the deadline
/// (when it starts to hurt), computed from the contest data in SCO, with the arithmetic as text lines.
///
/// Money comes only from price fields that are in the dataset; nothing is estimated or invented:
///   purchase cost of a part = SC_Data.PurchaseOrderLine.value / quantity, averaged over the part's PO lines
///                             (purchaseOrderLines.csv Value, Quantity); see CrunchCo.BI.Util.UnitCost
///   price of a gift basket  = SC_Data.SalesOrderLine.value / quantity (salesOrderLines.csv Value, Quantity)
///   value of a store order  = SC_Data.SalesOrder.orderValue (salesOrders.csv OrderValue)
/// Demand comes from SCO's demand plan, SC_Data.DemandPlan.DailyDemand (demandPlan.csv Quantity / PeriodLength),
/// exploded to parts through SC_Data.BOM (BOM.csv).
Class CrunchCo.API.Cost
{

/// Days ahead the stock run-out check looks.
Parameter HORIZON = 60;

// ---------- pure arithmetic: no data access, unit-tested by hand ----------

/// units x unit price, rounded to whole dollars.
ClassMethod Usd(units As %Numeric, unitPrice As %Numeric) As %Integer [ CodeMode = expression ]
{
+$fnumber(units * unitPrice, "", 0)
}

/// Day offset (0 = the as-of day) on which the cumulative daily need first exceeds the stock on hand,
/// so that day's need can no longer be met in full. "" when the stock lasts the whole list.
ClassMethod FirstShort(onHand As %Numeric, needs As %List) As %String
{
    set cum = 0, day = ""
    for i=1:1:$listlength(needs) {
        set cum = cum + $listget(needs, i, 0)
        if cum > onHand { set day = i - 1  quit }
    }
    quit day
}

/// One "cost of waiting" object. usd "" = no money figure in the data for this entry.
ClassMethod Make(units As %Numeric, unitLabel As %String, usd As %Numeric, usdLabel As %String, deadline As %String, deadlineLabel As %String, ifWait As %String, math As %DynamicArray, asOf As %String) As %DynamicObject
{
    set c = {"units":(+units), "unitLabel":(unitLabel), "usdLabel":(usdLabel), "deadline":(deadline), "deadlineLabel":(deadlineLabel), "ifWait":(ifWait), "math":(math)}
    if usd = "" { do c.%Set("usd", "", "null") } else { set c.usd = +usd }
    // overdue: the deadline is before the as-of day; today: it is the as-of day
    set dl = $extract(deadline, 1, 10)
    do c.%Set("overdue", (dl '= "") && (asOf ] dl), "boolean")
    do c.%Set("today", dl = asOf, "boolean")
    quit c
}

// ---------- data: one function per kind of entry ----------

/// Store orders not shipped by the date we committed to (same population as Monday.LateOrders).
ClassMethod Orders(m As %DynamicObject) As %DynamicObject
{
    // timestamps are compared as ODBC strings ("2026-12-11" sorts before "2026-12-11 09:00:00")
    set asOf = m.asOf, next = $zdate($zdateh(asOf, 3) + 1, 3)
    &sql(SELECT COUNT(*), SUM(orderValue),
                SUM(CASE WHEN committedDeliveryDate < :asOf THEN 1 ELSE 0 END),
                SUM(CASE WHEN committedDeliveryDate >= :asOf AND committedDeliveryDate < :next THEN 1 ELSE 0 END),
                MIN(committedDeliveryDate)
         INTO :n, :value, :lateAtStore, :dueToday, :firstDelivery
         FROM SC_Data.SalesOrder WHERE orderStatus IN ('Open','PartialShip') AND committedShipDate < :asOf)
    &sql(SELECT SUM(l.quantity) INTO :baskets FROM SC_Data.SalesOrderLine l JOIN SC_Data.SalesOrder o ON o.uid = l.salesOrderId
         WHERE o.orderStatus IN ('Open','PartialShip') AND o.committedShipDate < :asOf)
    &sql(SELECT COUNT(*), SUM(orderValue) INTO :nNext, :vNext FROM SC_Data.SalesOrder
         WHERE orderStatus IN ('Open','PartialShip') AND committedShipDate >= :asOf AND committedShipDate < :next)
    set n = +$get(n), value = +$get(value), baskets = +$get(baskets), lateAtStore = +$get(lateAtStore), dueToday = +$get(dueToday)
    set nNext = +$get(nNext), vNext = +$get(vNext)
    set deadline = $select((lateAtStore + dueToday) > 0: asOf, 1: $extract($get(firstDelivery), 1, 10))
    // the label reads after the deadline, which the page shows in bold ("Today: 7 are due at ...")
    set dlLabel = $select(lateAtStore + dueToday = 0: "the first delivery promised to a store",
        1: $select(dueToday: dueToday_" are due at the store", 1: "")_$select(dueToday && lateAtStore: ", ", 1: "")_$select(lateAtStore: lateAtStore_" are already late there", 1: ""))
    set math = [
        (n_" store orders are open or part-shipped and their committed ship date is before "_..Day(asOf)_" (SC_Data.SalesOrder)."),
        ($fnumber(baskets, ",")_" baskets = sum of SalesOrderLine.quantity on those orders."),
        ("$"_$fnumber(value, ",", 2)_" = sum of SalesOrder.orderValue on those orders (dataset field OrderValue)."),
        ("Deadline: "_lateAtStore_" have passed the delivery date we promised the store, "_dueToday_" more are promised for today.")]
    if nNext do math.%Push("Each day adds more: "_nNext_" orders ($"_$fnumber(vNext, ",", 2)_") are due to ship today and are late tomorrow.")
    quit ..Make(baskets, "baskets", ..Usd(value, 1), "store order value", deadline, dlLabel,
        "Every day these wait, stores go without them"_$select(nNext: ", and "_nNext_" more orders ($"_$fnumber(vNext, ",", 0)_") join the list tomorrow", 1: "")_".", math, asOf)
}

/// Damp air at the docks: the cookie and candy stock it can soften or make sticky, at purchase cost.
/// after = 1 for a spell that is over (check the dock now).
ClassMethod Humidity(m As %DynamicObject, iss As %DynamicObject, after As %Boolean = 0) As %DynamicObject
{
    set units = 0, usd = 0, math = [], cats = ""
    set it = m.inventory.items.%GetIterator()
    while it.%GetNext(, .row) {
        continue:(row.category '= "Candy")&&(row.category '= "Cookies")
        set q = row.shippable + row.tooSoon
        continue:'q
        set v = q * row.unitCost, units = units + q, usd = usd + v
        do math.%Push(row.name_": "_$fnumber(q, ",")_" units x $"_$fnumber(row.unitCost, ",", 2)_" = $"_$fnumber(v, ",", 0))
    }
    set usd = +$fnumber(usd, "", 0)
    do math.%Push("Purchase cost per unit = PurchaseOrderLine.value / quantity for the item (dataset fields Value, Quantity).")
    do math.%Push("Upper bound: all cookie and candy stock in the warehouse (shippable plus too close to ship). The data has no bin locations, so we can't tell how much sits near the doors.")
    set start = $translate($extract(iss.start, 1, 16), " ", "T"), end = $translate($extract(iss.end, 1, 16), " ", "T")
    if after {
        quit ..Make(units, "cookie and candy units", usd, "at purchase cost, upper bound", m.asOf, "the spell ended "_..Day(end)_" "_$extract(end, 12, 16)_": check before the next pick",
            "Damp goods packed into store baskets come back as complaints; check before the next pick.", math, m.asOf)
    }
    quit ..Make(units, "cookie and candy units", usd, "at purchase cost, upper bound", start, "damp air reaches the docks",
        "If the dock doors stay open from "_..Day(start)_" "_$extract(start, 12, 16)_", this stock sits in air at up to "_iss.peakDockRH_"% RH for "_iss.hours_" h.", math, m.asOf)
}

/// Parts below minimum stock: when the planned demand empties the shelf, and which gift baskets can't be
/// built from that day (demand plan x BOM, basket prices from the sales order lines).
ClassMethod Stock(m As %DynamicObject) As %DynamicObject
{
    set asOfH = $zdateh(m.asOf, 3), n = ..#HORIZON
    do ..Demand(asOfH, n, .basket, .part)
    // first short day of every part (on-hand shippable stock only)
    set it = m.inventory.items.%GetIterator()
    while it.%GetNext(, .row) {
        set needs = "" for d=0:1:n-1 { set needs = needs_$listbuild(+$get(part(row.item, d))) }
        set short(row.item) = ..FirstShort(row.shippable, needs), name(row.item) = row.name
    }
    set math = [], first = "", gapUnits = 0, gapUsd = 0, firstNames = ""
    set it = m.inventory.items.%GetIterator()
    while it.%GetNext(, .row) {
        continue:'row.belowMin
        set gap = row.minStock - row.shippable, gapUnits = gapUnits + gap, gapUsd = gapUsd + (gap * row.unitCost)
        set rate = +$get(part(row.item, 0)), s = short(row.item)
        if (s '= "") && ((first = "") || (s < first)) set first = s, firstNames = ""
        if (s '= "") && (s = first) set firstNames = firstNames_$listbuild(row.name)
        do math.%Push(row.name_": "_$fnumber(row.shippable, ",")_" on hand, the plan uses "_$fnumber(rate, ",", 1)_"/day ("_..Uses(row.item, .basket)_") -> "_$select(s = "": "lasts the next "_n_" days", 1: "runs short "_..Day($zdate(asOfH + s, 3))))
    }
    set gapUsd = +$fnumber(gapUsd, "", 0)
    if first = "" {
        do math.%Push("Refilling to the minimum: "_$fnumber(gapUnits, ",")_" units at purchase cost = $"_$fnumber(gapUsd, ",")_".")
        quit ..Make(gapUnits, "units below minimum", gapUsd, "to refill, at purchase cost", "", "no shelf runs empty in the next "_n_" days at the planned demand", "", math, m.asOf)
    }
    // baskets that need a part that has run short by that day
    set blockedQ = 0, blockedV = 0, blockedTxt = "", prices = ..BasketPrices()
    set p = "" for { set p = $order(basket(p)) quit:p=""
        set q = +$get(basket(p, first))
        continue:'q
        set by = "", rs = ##class(%SQL.Statement).%ExecDirect(, "SELECT itemId FROM SC_Data.BOM WHERE productId = ? AND (isAlternate IS NULL OR isAlternate = 0)", p)
        while rs.%Next() { set comp = rs.itemId  if ($get(short(comp)) '= "") && (short(comp) <= first) set by = by_$listbuild(comp) }
        continue:by=""
        set price = +prices.%Get(p), blockedQ = blockedQ + q, blockedV = blockedV + (q * price)
        set blockedTxt = blockedTxt_$select(blockedTxt = "": "", 1: " + ")_$fnumber(q, "", 1)_" x $"_$fnumber(price, "", 2)_" "_##class(CrunchCo.BI.Util).ProductName(p)
    }
    set day = $zdate(asOfH + first, 3)
    do math.%Push("Baskets the plan needs on "_..Day(day)_" that use a part that has run short: "_blockedTxt_" = $"_$fnumber(blockedV, ",", 0)_" a day.")
    do math.%Push("Basket price = SalesOrderLine.value / quantity; demand = SCO's DemandPlan.DailyDemand x the BOM quantity. On-hand stock only: the overdue trucks would fix it, which is why receiving comes first.")
    do math.%Push("Refilling to the minimum instead: "_$fnumber(gapUnits, ",")_" units at purchase cost = $"_$fnumber(gapUsd, ",")_" (the Draft PO buttons).")
    set names = "" for i=1:1:$listlength(firstNames) { set names = names_$select(i = 1: "", i = $listlength(firstNames): " and ", 1: ", ")_$piece($list(firstNames, i), " (")  }
    quit ..Make(+$fnumber(blockedQ, "", 0), "baskets a day can't be built", +$fnumber(blockedV, "", 0), "a day in basket sales", day, names_" run"_$select($listlength(firstNames) = 1: "s", 1: "")_" short",
        "If the overdue trucks don't arrive, from "_..Day(day)_" up to "_$fnumber(blockedQ, "", 0)_" baskets a day ($"_$fnumber(blockedV, ",", 0)_") can't be built.", math, m.asOf)
}

/// Supplier calls: what is on the road from these suppliers that will miss the date they committed to.
ClassMethod Suppliers(m As %DynamicObject, names As %DynamicArray) As %DynamicObject
{
    set asOfH = $zdateh(m.asOf, 3), units = 0, usd = 0, ships = 0, byNeed = 0
    set it = names.%GetIterator()
    while it.%GetNext(, .nm) {
        set sid = ##class(CrunchCo.API.Actions).SupplierId(nm)
        continue:sid=""
        set rs = ##class(%SQL.Statement).%ExecDirect(, "SELECT s.uid, s.estimatedTimeOfArrival AS eta, s.committedTimeOfArrival AS com, l.quantityShipped AS q, pol.value AS v, pol.quantity AS pq FROM SC_Data.SupplyShipment s JOIN SC_Data.SupplyShipmentLine l ON l.supplyShipmentId = s.uid LEFT JOIN SC_Data.PurchaseOrderLine pol ON pol.uid = l.purchaseOrderLineId WHERE s.supplierId = ? AND s.actualTimeOfArrival IS NULL ORDER BY s.uid", sid)
        set last = ""
        while rs.%Next() {
            continue:##class(CrunchCo.BI.Util).PromiseStatus("", ##class(CrunchCo.BI.Util).DayOf(rs.eta), ##class(CrunchCo.BI.Util).DayOf(rs.com))'="In transit - will miss"
            set units = units + rs.q
            set:+rs.pq usd = usd + (rs.q * rs.v / rs.pq)
            if rs.uid '= last {
                set ships = ships + 1, last = rs.uid, need = ##class(CrunchCo.BI.Util).ShipmentRequestedDay(rs.uid)
                if need '= "" set byDay(need, rs.uid) = ##class(CrunchCo.BI.Util).DayOf(rs.eta)
                if (need '= "") && (need < asOfH) set byNeed = byNeed + 1
            }
        }
    }
    // the earliest need date, how many trucks are needed that day and their ETAs
    set firstNeed = $order(byDay("")), nFirst = 0, etaLo = "", etaHi = "", u = ""
    if firstNeed '= "" for { set u = $order(byDay(firstNeed, u), 1, e) quit:u=""  set nFirst = nFirst + 1  set:(etaLo="")||(e<etaLo) etaLo = e  set:(etaHi="")||(e>etaHi) etaHi = e }
    set etas = $select(etaLo = "": "", etaLo = etaHi: ..Day($zdate(etaLo, 3)), 1: ..Day($zdate(etaLo, 3))_" to "_..Day($zdate(etaHi, 3)))
    set usd = +$fnumber(usd, "", 0), deadline = $select(firstNeed = "": "", 1: $zdate(firstNeed, 3))
    set dlLabel = $select(deadline = "": "", firstNeed < asOfH: byNeed_" of the "_ships_" trucks are past the date we needed",
        1: $select(nFirst = 1: "a truck is needed, its ETA is ", 1: nFirst_" trucks are needed, ETAs ")_etas)
    set math = [
        (ships_" shipment"_$select(ships = 1: "", 1: "s")_" on the road with an ETA after the date the supplier committed to (SC_Data.SupplyShipment)."),
        ($fnumber(units, ",")_" units = sum of SupplyShipmentLine.quantityShipped on them."),
        ("$"_$fnumber(usd, ",")_" = each line's units x its purchase order line's value / quantity (dataset fields Value, Quantity)."),
        ("Deadline = the earliest date we asked for on those shipments (the PO requested date): "_..Day(deadline)_$select(byNeed: "; "_byNeed_" of them are already past it", 1: "")_".")]
    quit ..Make(units, "units on late trucks", usd, "at purchase cost", deadline, dlLabel,
        "Every day without a call, these "_ships_" trucks stay late and the next promises are made the same way.", math, m.asOf)
}

/// Expired stock still on the shelves: the money is already lost, the risk is packing it.
ClassMethod Expired(m As %DynamicObject) As %DynamicObject
{
    set math = [], it = m.inventory.items.%GetIterator()
    while it.%GetNext(, .row) {
        continue:'row.expired
        do math.%Push(row.name_": "_$fnumber(row.expired, ",")_" x $"_$fnumber(row.unitCost, ",", 2)_" = $"_$fnumber(row.expired * row.unitCost, ",", 0))
    }
    set t = m.inventory.totals
    do math.%Push("Total $"_$fnumber(t.expiredValue, ",")_" at purchase cost (PurchaseOrderLine.value / quantity). Already lost: waiting adds no cost, only the risk of packing an expired lot.")
    quit ..Make(t.expired, "expired units", t.expiredValue, "already written off, at purchase cost", m.asOf, "before the next pick",
        "No new loss, but until they are pulled "_t.expiredLots_" expired lots sit where a picker can grab them.", math, m.asOf)
}

/// Stock that expires before the ship cutoff: what a week of waiting loses for good.
ClassMethod TooSoon(m As %DynamicObject) As %DynamicObject
{
    set asOf = m.asOf, asOfH = $zdateh(asOf, 3), weekEnd = $zdate(asOfH + 7, 3), wh = ##class(CrunchCo.Config).Get("warehouse")
    set units = 0, usd = 0, lots = 0, first = ""
    set rs = ##class(%SQL.Statement).%ExecDirect(, "SELECT productId, quantity, expirationDate FROM SC_Data.ProductInventory WHERE siteLocationId = ? AND quantity > 0 AND expirationDate >= ? AND expirationDate < ? ORDER BY expirationDate", wh, asOf, weekEnd)
    while rs.%Next() {
        set lots = lots + 1, units = units + rs.quantity, usd = usd + (rs.quantity * ##class(CrunchCo.BI.Util).UnitCost(rs.productId))
        set:first="" first = rs.expirationDate
    }
    set usd = +$fnumber(usd, "", 0), t = m.inventory.totals, first = $translate($extract(first, 1, 16), " ", "T")
    set math = [
        ($fnumber(t.tooSoon, ",")_" units ($"_$fnumber(t.tooSoonValue, ",")_" at purchase cost) expire before "_..Day(m.shipCutoff)_", so they can't go to stores."),
        ($fnumber(units, ",")_" of them ("_lots_" lots) expire within 7 days, before "_..Day(weekEnd)_": $"_$fnumber(usd, ",")_" = each lot's units x its item's PurchaseOrderLine.value / quantity."),
        ("Deadline: the first of those lots expires "_..Day(first)_" "_$extract(first, 12, 16)_".")]
    quit ..Make(units, "units expire within a week", usd, "at purchase cost", first, "the first of these "_lots_" lots expires",
        "Wait a week and "_$fnumber(units, ",")_" units ($"_$fnumber(usd, ",")_") expire before anyone can sell or donate them.", math, asOf)
}

/// Store deliveries on the road that will arrive after the date we promised.
ClassMethod InTransit(m As %DynamicObject) As %DynamicObject
{
    set asOf = m.asOf, n = 0, value = 0, baskets = 0, late = 0, next = ""
    // candidates: an in-transit shipment with an ETA after the order's committed delivery date; the cube rule decides
    set rs = ##class(%SQL.Statement).%ExecDirect(, "SELECT o.uid, o.orderValue, o.committedDeliveryDate AS cdel FROM SC_Data.SalesOrder o WHERE o.committedDeliveryDate IS NOT NULL AND EXISTS (SELECT 1 FROM SC_Data.SalesShipmentLine l JOIN SC_Data.SalesShipment s ON s.uid = l.salesShipmentId WHERE l.salesOrderId = o.uid AND s.status = 'Shipped' AND s.actualTimeOfArrival IS NULL AND s.estimatedTimeOfArrival > o.committedDeliveryDate)")
    while rs.%Next() {
        continue:##class(CrunchCo.BI.Util).SalesOrderLateStatus(rs.uid)'="Late - in transit"
        set n = n + 1, value = value + rs.orderValue, uid = rs.uid, d = $extract(rs.cdel, 1, 10)
        &sql(SELECT SUM(quantity) INTO :q FROM SC_Data.SalesOrderLine WHERE salesOrderId = :uid)
        set baskets = baskets + $get(q)
        if asOf ] d { set late = late + 1 } elseif (next = "") || (next ] d) { set next = d }
    }
    set deadline = $select(next '= "": next, 1: asOf)
    set dlLabel = $select(next '= "": "the next delivery we promised a store falls due", 1: "")_$select((next '= "") && late: ", ", 1: "")_$select(late: late_" are already past their date", 1: "")
    set math = [
        (n_" store orders have a shipment on the road with an ETA after the delivery date we promised the store (SCO issue KPI LateSalesOrders, status Late - in transit)."),
        ($fnumber(baskets, ",")_" baskets = sum of SalesOrderLine.quantity; $"_$fnumber(value, ",", 2)_" = sum of SalesOrder.orderValue."),
        ("Deadline: "_late_" of them are already past the promised date; the next promise falls due "_..Day(next)_".")]
    quit ..Make(baskets, "baskets arriving late", ..Usd(value, 1), "store order value", deadline, dlLabel,
        "A store that hears nothing finds out at its door; a call "_$select(next = asOf: "today", 1: "before "_..Day(next))_" lets it re-plan its shelves.", math, asOf)
}

/// Production errors: no money figure in the data; what is at stake is the humidity alert itself.
ClassMethod Integration(m As %DynamicObject) As %DynamicObject
{
    set units = 0, it = m.inventory.items.%GetIterator()
    while it.%GetNext(, .row) { set:(row.category = "Candy")||(row.category = "Cookies") units = units + row.shippable + row.tooSoon }
    quit ..Make(units, "cookie and candy units rely on the alert", "", "no money figure: the data has none for a missed alert", m.asOf, "the alert can't fire until the feed works",
        "While the feed fails, a damp spell raises no SCO issue and nobody shuts the dock doors.",
        [("The humidity alert protects the cookie and candy stock ("_$fnumber(units, ",")_" units); there is no price for a missed alert in the data, so no dollar figure is shown.")], m.asOf)
}

// ---------- data helpers ----------

/// Daily demand from SCO's demand plan at the warehouse, for n days from asOfH (d = 0 is the as-of day):
/// basket(product, d) = gift baskets per day; part(item, d) = parts per day through the BOM (no alternates).
ClassMethod Demand(asOfH As %Integer, n As %Integer, ByRef basket, ByRef part)
{
    kill basket, part
    set wh = ##class(CrunchCo.Config).Get("warehouse")
    set rs = ##class(%SQL.Statement).%ExecDirect(, "SELECT productId, startDate, timeFrameDays, quantity, DailyDemand FROM SC_Data.DemandPlan WHERE locationId = ? AND timeFrameDays > 0", wh)
    while rs.%Next() {
        set s = ##class(CrunchCo.BI.Util).DayOf(rs.startDate), len = +rs.timeFrameDays
        set rate = $select(rs.DailyDemand '= "": +rs.DailyDemand, 1: rs.quantity / len)
        for d=0:1:n-1 {
            set day = asOfH + d
            if (day >= s) && (day < (s + len)) set basket(rs.productId, d) = $get(basket(rs.productId, d)) + rate
        }
    }
    set rs = ##class(%SQL.Statement).%ExecDirect(, "SELECT productId, itemId, quantity FROM SC_Data.BOM WHERE isAlternate IS NULL OR isAlternate = 0")
    while rs.%Next() {
        set p = rs.productId, d = ""
        for { set d = $order(basket(p, d), 1, b) quit:d=""  set part(rs.itemId, d) = $get(part(rs.itemId, d)) + (b * rs.quantity) }
    }
}

/// "PROD004 14/day x1 + PROD007 11.7/day x2": which baskets use a part on the as-of day.
ClassMethod Uses(item As %String, ByRef basket) As %String
{
    set out = ""
    set rs = ##class(%SQL.Statement).%ExecDirect(, "SELECT productId, quantity FROM SC_Data.BOM WHERE itemId = ? AND (isAlternate IS NULL OR isAlternate = 0) ORDER BY productId", item)
    while rs.%Next() {
        set b = +$get(basket(rs.productId, 0))
        continue:'b
        set out = out_$select(out = "": "", 1: " + ")_##class(CrunchCo.BI.Util).ProductName(rs.productId)_" "_$fnumber(b, "", 1)_"/day x"_(+rs.quantity)
    }
    quit $select(out = "": "no basket planned today", 1: out)
}

/// Gift basket -> average price per basket from the sales order lines (value / quantity).
ClassMethod BasketPrices() As %DynamicObject
{
    set o = {}
    set rs = ##class(%SQL.Statement).%ExecDirect(, "SELECT productId, SUM(value) / NULLIF(SUM(quantity), 0) AS price FROM SC_Data.SalesOrderLine GROUP BY productId")
    while rs.%Next() { do o.%Set(rs.productId, +$fnumber(+rs.price, "", 2)) }
    quit o
}

/// "2026-12-12" or "2026-12-12T10:00" -> "Sat Dec 12"
ClassMethod Day(iso As %String) As %String
{
    quit:iso="" ""
    set h = $zdateh($extract(iso, 1, 10), 3, , , , , , , "")
    quit:h="" iso
    quit $piece($zdate(h, 11), " ")_" "_##class(CrunchCo.API.Monday).D($extract(iso, 1, 10))
}

}
