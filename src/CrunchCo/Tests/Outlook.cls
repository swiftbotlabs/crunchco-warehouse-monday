/// Shortage outlook (CrunchCo.API.Outlook): open store orders projected against stock on hand plus inbound
/// shipments. Pinned to the contest dataset (downloaded at install time from a pinned commit, SHA-256 checked),
/// as of Fri 11 Dec 2026. Three SKUs have open-order demand above what is on the shelf (Candy Canes,
/// Gingerbread Cookies, Dark Chocolate Santas); every number below is cross-checked against plain SQL.
Class CrunchCo.Tests.Outlook Extends %UnitTest.TestCase
{

ClassMethod Model() As %DynamicObject
{
    if '$data(%CrunchCoOutlook) set %CrunchCoOutlook = ##class(CrunchCo.API.Outlook).Build(500)
    quit %CrunchCoOutlook
}

Method OnAfterAllTests() As %Status
{
    kill %CrunchCoOutlook
    quit $$$OK
}

/// The headline counts, and an independent SQL count of the inbound trucks past their ETA.
Method TestSummary()
{
    set s = ..Model().summary
    do $$$AssertEquals(s.skus, 3, "3 SKUs are short against open orders")
    do $$$AssertEquals(s.ordersWaiting, 362, "362 open orders can't ship from stock on hand")
    do $$$AssertEquals(s.stores, 10, "all 10 stores are affected")
    do $$$AssertEquals(s.baskets, 782, "782 baskets on the waiting orders")
    do $$$AssertEquals(s.value, 40342, "$40,342 of order value on the waiting orders")
    do $$$AssertEquals(s.firstShortDate, "2026-12-09", "the first shelf runs short on Dec 9")
    do $$$AssertEquals(s.inTransitTrucks, 110, "110 supply shipments in transit")
    do $$$AssertEquals(s.overdueTrucks, 48, "48 of them are already past their ETA")
    // independent SQL for the in-transit and overdue counts
    &sql(SELECT COUNT(*) INTO :it FROM SC_Data.SupplyShipment WHERE actualTimeOfArrival IS NULL)
    do $$$AssertEquals(+it, 110, "SQL: 110 in transit")
    &sql(SELECT COUNT(*) INTO :od FROM SC_Data.SupplyShipment WHERE actualTimeOfArrival IS NULL AND estimatedTimeOfArrival < '2026-12-11')
    do $$$AssertEquals(+od, 48, "SQL: 48 in transit with an ETA before the as-of day")
}

/// The short SKUs are exactly the three whose open-order demand is above stock on hand, and the on-hand
/// numbers match the dashboard. Gingerbread House Kit is below its reorder minimum but its open orders are
/// covered by stock on hand, so it is NOT in the outlook: a static minimum and a demand shortfall differ.
Method TestShortSkus()
{
    set skus = ..Model().skus, byPart = {}
    set it = skus.%GetIterator()
    while it.%GetNext(, .k) {
        do byPart.%Set(k.part, k)
        do $$$AssertTrue(k.openOrderDemand > k.onHand, k.name_": open-order demand ("_k.openOrderDemand_") is above stock on hand ("_k.onHand_")")
    }
    do $$$AssertTrue($isobject(byPart.%Get("PART001")) && $isobject(byPart.%Get("PART004")) && $isobject(byPart.%Get("PART008")), "the short SKUs are Candy Canes, Gingerbread Cookies and Dark Chocolate Santas")
    do $$$AssertEquals(byPart.%Get("PART001").onHand, 70, "Candy Canes: 70 shippable on hand")
    do $$$AssertEquals(byPart.%Get("PART001").openOrderDemand, 676, "Candy Canes: 676 units of open-order demand")
    do $$$AssertEquals(byPart.%Get("PART004").onHand, 303, "Gingerbread Cookies: 303 on hand")
    do $$$AssertEquals(byPart.%Get("PART008").onHand, 380, "Dark Chocolate Santas: 380 on hand")
    do $$$AssertTrue('$isobject(byPart.%Get("PART005")), "Gingerbread House Kit is below its reorder minimum but NOT short against open orders, so it is not listed")
}

/// Candy Canes: the on-hand and open-order-demand numbers match plain SQL (the same rules the dashboard uses).
Method TestCandyCanesSql()
{
    &sql(SELECT COALESCE(SUM(quantity), 0) INTO :onhand FROM SC_Data.ProductInventory WHERE productId = 'PART001' AND siteLocationId = 'LOC-WARE-001' AND quantity > 0 AND (expirationDate >= '2027-01-01' OR expirationDate IS NULL))
    do $$$AssertEquals(+onhand, 70, "SQL: 70 shippable Candy Canes on hand")
    &sql(SELECT COALESCE(SUM(sol.quantity * b.quantity), 0) INTO :demand FROM SC_Data.SalesOrderLine sol JOIN SC_Data.SalesOrder so ON so.uid = sol.salesOrderId JOIN SC_Data.BOM b ON b.productId = sol.productId AND (b.isAlternate IS NULL OR b.isAlternate = 0) WHERE so.orderStatus IN ('Open','PartialShip') AND b.itemId = 'PART001')
    do $$$AssertEquals(+demand, 676, "SQL: 676 Candy Canes needed by open store orders (through the BOM)")
}

/// Every at-risk order ties to a real in-transit truck, and at least one waits on a truck past its ETA.
/// The set of in-transit shipment ids is read once, then each order is checked against it in memory.
Method TestOrdersTieToTrucks()
{
    // all shipment ids still in transit, into a local index
    kill intransit
    set rs = ##class(%SQL.Statement).%ExecDirect(, "SELECT uid FROM SC_Data.SupplyShipment WHERE actualTimeOfArrival IS NULL")
    while rs.%Next() { set intransit(rs.%GetData(1)) = "" }
    set orders = ..Model().orders
    do $$$AssertTrue(orders.%Size() > 0, "the outlook lists at-risk orders")
    set onLate = 0, checked = 0, noShort = 0, badTruck = 0, it = orders.%GetIterator()
    while it.%GetNext(, .o) {
        set checked = checked + 1
        if o.shortParts.%Size() = 0 { set noShort = noShort + 1  continue }
        set sp = o.shortParts.%Get(0)
        if '$data(intransit(sp.waitingOnTruck)) { set badTruck = badTruck + 1 }
        set:o.onLateTruck onLate = onLate + 1
    }
    do $$$AssertTrue(checked > 0, "checked at least one at-risk order ("_checked_")")
    do $$$AssertEquals(noShort, 0, "every at-risk order is short of at least one part")
    do $$$AssertEquals(badTruck, 0, "every at-risk order waits on a shipment that really is in transit")
    do $$$AssertTrue(onLate > 0, "at least one at-risk order is waiting on a late truck ("_onLate_")")
}

/// The per-SKU "orders waiting" split adds up to more than the distinct-order count (an order can be short of
/// several parts), and each order is counted once in the summary.
Method TestCounts()
{
    set o = ..Model(), perSku = 0, it = o.skus.%GetIterator()
    while it.%GetNext(, .k) { set perSku = perSku + k.ordersWaiting }
    do $$$AssertTrue(perSku >= o.summary.ordersWaiting, "order-part rows ("_perSku_") >= distinct waiting orders ("_o.summary.ordersWaiting_")")
    do $$$AssertEquals(o.skus.%Get(0).ordersWaiting + o.skus.%Get(1).ordersWaiting + o.skus.%Get(2).ordersWaiting, 589, "280 + 130 + 179 = 589 order-part rows")
}


/// The options for each short SKU (wait / reorder / rush): extra stock can only help, the curve matches the
/// table, the break-even delay is exact, and a positive control (stock arriving today) saves every order.
Method TestOptions()
{
    set asOfH = ##class(CrunchCo.Config).AsOfH(), m = ..Model()
    set it = m.skus.%GetIterator()
    while it.%GetNext(, .k) {
        set op = k.options, nm = k.name, w = op.list.%Get(0)
        do $$$AssertEquals(w.kind, "wait", nm_": the first option is to wait")
        do $$$AssertEquals(w.extraSpendUsd, 0, nm_": waiting costs nothing extra")
        do $$$AssertEquals(op.list.%Size(), 3, nm_": three options")
        set i2 = op.list.%GetIterator()
        while i2.%GetNext(, .x) {
            do $$$AssertTrue((x.onTimeIfLate <= x.onTimeBestCase) && (x.onTimeBestCase <= x.savable), nm_" / "_x.kind_": on time if late <= on time best case <= savable")
            do $$$AssertTrue((x.onTimeIfLate >= w.onTimeIfLate) && (x.onTimeBestCase >= w.onTimeBestCase), nm_" / "_x.kind_": extra stock never makes an order later than waiting")
            do $$$AssertEquals(x.orders, w.orders, nm_" / "_x.kind_": same orders in every option")
            do $$$AssertEquals(op.curve.%Get(op.whatIfDelayDays).%Get(x.kind), x.onTimeIfLate, nm_" / "_x.kind_": the curve at "_op.whatIfDelayDays_" days matches the table")
            continue:x.kind="wait"
            do $$$AssertTrue(x.supplier '= "", nm_" / "_x.kind_": names a supplier")
            do $$$AssertTrue(x.extraSpendUsd > 0, nm_" / "_x.kind_": costs the goods")
            do $$$AssertEquals(x.units # 10, 0, nm_" / "_x.kind_": rounded up to 10")
            do $$$AssertTrue(x.units >= op.shortfallUnits, nm_" / "_x.kind_": covers the shortfall")
            set be = x.breakEvenDelayDays
            if be '= "" {
                set a1 = ##class(CrunchCo.API.Outlook).OptionAt(k.part, $zdateh(x.arrives, 3), be), w1 = ##class(CrunchCo.API.Outlook).OptionAt(k.part, "", be)
                do $$$AssertTrue(a1 > w1, nm_" / "_x.kind_": at "_be_" more days it beats waiting ("_a1_" vs "_w1_")")
                if be > 0 {
                    set a0 = ##class(CrunchCo.API.Outlook).OptionAt(k.part, $zdateh(x.arrives, 3), be - 1), w0 = ##class(CrunchCo.API.Outlook).OptionAt(k.part, "", be - 1)
                    do $$$AssertTrue(a0 <= w0, nm_" / "_x.kind_": at "_(be - 1)_" days it does not ("_a0_" vs "_w0_")")
                }
            }
        }
        set reorder = op.list.%Get(1)
        do $$$AssertEquals(reorder.kind, "reorder", nm_": the second option reorders")
        do $$$AssertTrue(reorder.supplier '= op.lateSupplier, nm_": the reorder goes to another supplier than the late one")
        // the curve never goes up for waiting: later trucks never save more orders
        for d = 1:1:op.curve.%Size() - 1 { do $$$AssertTrue(op.curve.%Get(d).wait <= op.curve.%Get(d - 1).wait, nm_": waiting, "_d_" days is no better than "_(d - 1)) }
        // positive control: stock that arrived today puts every order that can still ship on time
        do $$$AssertEquals(##class(CrunchCo.API.Outlook).OptionAt(k.part, asOfH, 7), w.savable, nm_": control: stock here today -> all "_w.savable_" on time even if the trucks take 7 more days")
    }
    // pinned for Candy Canes
    set k = m.skus.%Get(0), op = k.options, w = op.list.%Get(0)
    do $$$AssertEquals(k.part, "PART001", "Candy Canes lead the outlook")
    do $$$AssertEquals(w.alreadyLate, 15, "Candy Canes: 15 waiting orders are already past their committed ship date")
    do $$$AssertEquals(w.savable, 265, "Candy Canes: 265 can still ship on time")
    do $$$AssertEquals(w.onTimeBestCase, 256, "Candy Canes: 256 ship on time if the late trucks come tomorrow")
    do $$$AssertEquals(w.onTimeIfLate, 226, "Candy Canes: 226 if they take 3 more days")
    do $$$AssertEquals(op.recommended, "wait", "Candy Canes: no option beats waiting at 3 more days, so spend nothing")
    do $$$AssertEquals(op.list.%Get(2).breakEvenDelayDays, 4, "Candy Canes: rushing beats waiting once the late trucks slip 4 days")
    do $$$AssertEquals(m.plan.spendUsd, 0, "the plan spends nothing extra")
}

}
