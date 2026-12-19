/// What waiting costs (CrunchCo.API.Cost): the pure arithmetic by hand, then every entry of "Do this first"
/// on the contest dataset (downloaded at install time from a pinned commit, every file SHA-256 checked).
/// The expected numbers below were worked out by hand from the CSV rows named in each comment.
Class CrunchCo.Tests.Cost Extends %UnitTest.TestCase
{

/// Units x price, the run-out day and the deadline flags, with no data access.
Method TestArithmetic()
{
    set c = "CrunchCo.API.Cost"
    do $$$AssertEquals($classmethod(c, "Usd", 630, 2.5), 1575, "630 Candy Canes x $2.50 = $1,575")
    do $$$AssertEquals($classmethod(c, "Usd", 8673.27, 1), 8673, "$8,673.27 rounds to $8,673")
    do $$$AssertEquals($classmethod(c, "Usd", 28294, 4.25), 120250, "28,294 x $4.25 = $120,249.50, rounds up to $120,250")
    // Candy Canes: 70 on hand, 37.33 a day. Day 0 needs 37.33 (left 32.67), day 1 brings the total to 74.67 > 70.
    set need = 420 / 30 + (2 * 350 / 30), needs = ""
    for i=1:1:10 { set needs = needs_$listbuild(need) }
    do $$$AssertEquals($classmethod(c, "FirstShort", 70, needs), 1, "70 on hand at 37.33 a day: short on day 1")
    do $$$AssertEquals($classmethod(c, "FirstShort", 70, $listbuild(70, 1)), 1, "exactly enough on day 0 is not short")
    do $$$AssertEquals($classmethod(c, "FirstShort", 69, $listbuild(70)), 0, "less than one day's need: short today")
    do $$$AssertEquals($classmethod(c, "FirstShort", 100, $listbuild(10, 10)), "", "lasts the whole horizon: no day")
    // deadline flags against the as-of day
    set k = $classmethod(c, "Make", 1, "u", 1, "l", "2026-12-02", "", "", [], "2026-12-11")
    do $$$AssertTrue(k.overdue && 'k.today, "Dec 2 is overdue on Dec 11")
    set k = $classmethod(c, "Make", 1, "u", 1, "l", "2026-12-11T10:00", "", "", [], "2026-12-11")
    do $$$AssertTrue(k.today && 'k.overdue, "Dec 11 10:00 is today")
    set k = $classmethod(c, "Make", 1, "u", "", "l", "2026-12-12", "", "", [], "2026-12-11")
    do $$$AssertTrue('k.today && 'k.overdue && (k.%GetTypeOf("usd") = "null"), "Dec 12 is ahead; no money figure is null, not 0")
}

/// Hand-checked: Candy Canes (PART001) on Fri Dec 11. demandPlan.csv: PROD004 from 2026-12-08, 30 days, 420
/// (14 a day); PROD007 from 2026-12-08, 30 days, 350 (11.67 a day); PROD002 starts 2026-12-15, so not yet.
/// BOM.csv: BOM-0016 PROD004 x1, BOM-0029 PROD007 x2. Need = 14 + 2 x 11.67 = 37.33 a day.
Method TestCandyCanesDemand()
{
    set asOfH = $zdateh("2026-12-11", 3)
    do ##class(CrunchCo.API.Cost).Demand(asOfH, 30, .basket, .part)
    do $$$AssertEquals($fnumber(part("PART001", 0), "", 4), "37.3333", "Candy Canes: 37.33 a day on Dec 11")
    do $$$AssertEquals($fnumber(basket("PROD004", 0), "", 4), "14.0000", "Gingerbread House Kit Basket: 420 / 30 days = 14 a day")
    do $$$AssertEquals($data(basket("PROD002", 0)), 0, "Peppermint Lovers Basket: no plan on Dec 11 (starts Dec 15)")
    do $$$AssertEquals($fnumber(basket("PROD002", 4), "", 4), "11.4286", "Peppermint Lovers Basket on Dec 15: 80 / 7 days")
    set needs = "" for d=0:1:29 { set needs = needs_$listbuild(+$get(part("PART001", d))) }
    do $$$AssertEquals(##class(CrunchCo.API.Cost).FirstShort(70, needs), 1, "70 Candy Canes run short on day 1 = Sat Dec 12")
}

/// The stock entry: three parts run short on Sat Dec 12, and these baskets need one of them that day:
/// PROD001 120/7 x $39.99 + PROD003 400/7 x $59.99 + PROD004 420/30 x $44.99 + PROD007 350/30 x $89.99
/// + PROD008 310/7 x $54.99 = 685.54 + 3,428.00 + 629.86 + 1,049.88 + 2,435.27 = $8,228.56 a day,
/// 17.14 + 57.14 + 14 + 11.67 + 44.29 = 144.24 baskets a day.
Method TestStock()
{
    set c = ##class(CrunchCo.API.Cost).Stock(..Model())
    do $$$AssertEquals(c.deadline, "2026-12-12", "first shelf runs empty Sat Dec 12")
    do $$$AssertEquals(c.units, 144, "144 baskets a day can't be built")
    do $$$AssertEquals(c.usd, 8229, "$8,229 a day in basket sales (hand: $8,228.56)")
    do $$$AssertTrue(c.deadlineLabel [ "Candy Canes, Gingerbread Cookies and Dark Chocolate Santas", "the three parts that run short are named")
    // Gingerbread House Kit: 480 on hand at 14 + 11.67 = 25.67 a day -> 18.7 days -> short on day 18 = Tue Dec 29
    set found = 0, it = c.math.%GetIterator()
    while it.%GetNext(, .t) { set:(t [ "Gingerbread House Kit: 480 on hand")&&(t [ "runs short Tue Dec 29") found = 1 }
    do $$$AssertTrue(found, "Gingerbread House Kit runs short Tue Dec 29")
}

/// Store orders not shipped: the same 93 orders as the late-orders panel, valued from SalesOrder.orderValue.
Method TestOrders()
{
    set m = ..Model(), c = ##class(CrunchCo.API.Cost).Orders(m)
    do $$$AssertEquals(m.lateOrders.overdueCount, 93, "93 overdue orders")
    do $$$AssertEquals(c.usd, 8673, "$8,673 (8,673.27) store order value")
    do $$$AssertEquals(c.units, 173, "173 baskets on them")
    &sql(SELECT SUM(l.quantity) INTO :q FROM SC_Data.SalesOrderLine l WHERE l.salesOrderId IN
         (SELECT uid FROM SC_Data.SalesOrder WHERE orderStatus IN ('Open','PartialShip') AND committedShipDate < '2026-12-11'))
    do $$$AssertEquals(+q, 173, "SQL cross-check: 173 baskets")
    do $$$AssertTrue(c.today, "deadline is today")
    do $$$AssertEquals(c.deadlineLabel, "7 are due at the store, 11 are already late there", "7 due today, 11 already late at the store")
    do $$$AssertTrue(c.ifWait [ "16 more orders ($1,805)", "16 more orders ($1,804.65) are due to ship today")
}

/// Supplier calls: shipments on the road that will miss the committed date, valued at their PO line price.
/// The shipment count must equal what the cube CrunchCoSupplierDelivery counts for every supplier.
Method TestSuppliers()
{
    set m = ..Model(), cost = "CrunchCo.API.Cost"
    set c = $classmethod(cost, "Suppliers", m, ["Golden Oven Bakery"])
    do $$$AssertEquals(c.units, 1760, "Golden Oven Bakery: 1,760 units on late trucks")
    do $$$AssertEquals(c.deadline, "2026-12-12", "two of its trucks are needed Sat Dec 12")
    do $$$AssertEquals(c.deadlineLabel, "2 trucks are needed, ETAs Sun Dec 13 to Tue Dec 15", "with their ETAs")
    &sql(SELECT SUM(l.quantityShipped * pol.value / pol.quantity) INTO :v FROM SC_Data.SupplyShipment s
         JOIN SC_Data.SupplyShipmentLine l ON l.supplyShipmentId = s.uid JOIN SC_Data.PurchaseOrderLine pol ON pol.uid = l.purchaseOrderLineId
         WHERE s.supplierId = 'SUP-0002' AND s.actualTimeOfArrival IS NULL AND CAST(s.estimatedTimeOfArrival AS DATE) > CAST(s.committedTimeOfArrival AS DATE))
    do $$$AssertEquals(c.usd, +$fnumber(v, "", 0), "SQL cross-check of the money: $"_$fnumber(v, ",", 2))
    set c = $classmethod(cost, "Suppliers", m, ["Prairie Crunch Snacks"])
    do $$$AssertEquals(c.units, 3460, "Prairie Crunch Snacks: 3,460 units")
    do $$$AssertTrue(c.overdue, "already past the date we needed (Dec 2)")
    set it = m.suppliers.%GetIterator()
    while it.%GetNext(, .s) {
        set one = $classmethod(cost, "Suppliers", m, [(s.supplier)])
        do $$$AssertTrue(one.math.%Get(0) [ (s.willMissPromise_" shipment"), s.supplier_": "_s.willMissPromise_" late trucks, as in the cube")
    }
}

/// Expired and too-close stock; the humidity exposure; store deliveries arriving late.
Method TestStockAgeHumidityTransit()
{
    set m = ..Model(), cost = "CrunchCo.API.Cost"
    set c = $classmethod(cost, "Expired", m)
    do $$$AssertEquals(c.units, 5091, "5,091 expired units")
    do $$$AssertEquals(c.usd, 24601, "$24,601 at purchase cost (hand: 1,440 + 2,890 + 1,137.50 + 11,797.50 + 945 + 1,092.50 + 5,298 = 24,600.50)")
    set c = $classmethod(cost, "TooSoon", m)
    do $$$AssertEquals(c.units, 20531, "20,531 units expire within 7 days")
    do $$$AssertEquals(c.deadline, "2026-12-12T12:47", "first lot expires Sat Dec 12 12:47")
    &sql(SELECT SUM(quantity) INTO :q FROM SC_Data.ProductInventory WHERE siteLocationId = 'LOC-WARE-001' AND quantity > 0 AND expirationDate >= '2026-12-11' AND expirationDate < '2026-12-18')
    do $$$AssertEquals(c.units, +q, "SQL cross-check: lots expiring Dec 11-17")
    set iss = {"start":"2026-12-12 10:00:00", "end":"2026-12-13 10:00:00", "peakDockRH":77, "hours":25}
    set c = $classmethod(cost, "Humidity", m, iss)
    do $$$AssertEquals(c.units, 43731, "43,731 cookie and candy units")
    // 70 x 2.50 + 7,859 x 6 + 28,294 x 4.25 + 393 x 4.50 + 1,596 x 12 + 5,519 x 7.75 = 231,271.25
    do $$$AssertEquals(c.usd, 231271, "$231,271 at purchase cost")
    do $$$AssertEquals(c.deadline, "2026-12-12T10:00", "the spell starts Sat Dec 12 10:00")
    set c = $classmethod(cost, "InTransit", m)
    do $$$AssertEquals(c.usd, 7369, "$7,369 (7,368.59) of store orders arrive late")
    do $$$AssertEquals(c.units, 141, "141 baskets")
    do $$$AssertTrue(c.math.%Get(0) [ "64 store orders", "the same 64 orders as the SCO KPI breakdown")
}

/// Every entry of "Do this first" carries a cost, none of them an error.
Method TestEveryEntryHasACost()
{
    set acts = ..Model().actions, n = 0, it = acts.%GetIterator()
    do $$$AssertTrue(acts.%Size() >= 5, "at least 5 entries")
    while it.%GetNext(, .a) {
        set ok = $isobject(a.cost) && 'a.cost.%IsDefined("error") && (a.cost.units '= "") && (a.cost.math.%Size() > 0)
        do $$$AssertTrue(ok, "entry "_a.rank_" ("_a.area_") has a cost with its arithmetic")
        set n = n + ok
    }
    do $$$AssertEquals(n, acts.%Size(), "all entries costed")
}

ClassMethod Model() As %DynamicObject
{
    if '$data(%CrunchCoCostModel) set %CrunchCoCostModel = ##class(CrunchCo.API.Monday).Build()
    quit %CrunchCoCostModel
}

Method OnAfterAllTests() As %Status
{
    kill %CrunchCoCostModel
    quit $$$OK
}

}
