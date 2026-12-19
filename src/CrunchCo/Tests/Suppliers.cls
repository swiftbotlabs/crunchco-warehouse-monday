/// Supplier on-time delivery, measured two ways, pinned to the contest dataset (downloaded at install
/// time from a pinned commit, every file SHA-256 checked):
///  - kept its promise (KPI SupplierOnTimeDelivery, vs the committed date): 994 of 1,667 delivered shipments
///  - met our need (KPI SupplierNeedDateMet, vs the PO requested date): 1,381 of 1,667
/// The rules are also tested on their own, without the dataset.
Class CrunchCo.Tests.Suppliers Extends %UnitTest.TestCase
{

/// The pure rules, by day: on the committed / requested day counts as on time.
Method TestRules()
{
    set u = "CrunchCo.BI.Util", d = $zdateh("2026-12-10", 3)
    do $$$AssertEquals($classmethod(u, "PromiseStatus", d, "", d), "Kept", "delivered on the committed day: kept")
    do $$$AssertEquals($classmethod(u, "PromiseStatus", d + 1, "", d), "Missed", "a day after the committed day: missed")
    do $$$AssertEquals($classmethod(u, "PromiseStatus", "", d + 2, d), "In transit - will miss", "in transit, ETA after the committed day")
    do $$$AssertEquals($classmethod(u, "PromiseStatus", "", d, d), "In transit - on track", "in transit, ETA on the committed day")
    do $$$AssertEquals($classmethod(u, "PromiseStatus", d, "", ""), "No commitment", "no committed date")
    do $$$AssertEquals($classmethod(u, "NeedStatus", d, "", d), "On time", "delivered on the requested day: on time")
    do $$$AssertEquals($classmethod(u, "NeedStatus", d + 1, "", d), "Late", "a day after the requested day: late")
    // the case behind the gap between the two numbers: the supplier promised Dec 10, we asked for Dec 13,
    // it came on Dec 11. It broke its promise but still met our need.
    do $$$AssertEquals($classmethod(u, "PromiseStatus", d + 1, "", d), "Missed", "promise Dec 10, delivered Dec 11: promise missed")
    do $$$AssertEquals($classmethod(u, "NeedStatus", d + 1, "", d + 3), "On time", "need Dec 13, delivered Dec 11: need met")
}

/// Both totals through SCO's KPI API (the code behind GET /api/SC/scbi/v1/kpi/values/{name}).
Method TestKpiTotals()
{
    set v = ..Total("SupplierOnTimeDelivery")
    do $$$AssertEquals(v.details.rawValue, 994, "kept its promise: 994 delivered shipments by the committed date")
    do $$$AssertEquals(v.details.baseValue, 1667, "out of 1,667 delivered")
    do $$$AssertEquals(v.value, 60, "SCO value 60 (59.6%)")
    set v = ..Total("SupplierNeedDateMet")
    do $$$AssertEquals(v.details.rawValue, 1381, "met our need: 1,381 delivered shipments by the PO requested date")
    do $$$AssertEquals(v.details.baseValue, 1667, "out of 1,667 delivered")
    do $$$AssertEquals(v.value, 83, "SCO value 83 (82.8%)")
}

/// The cube agrees with plain SQL on the source table (an independent count of the same rule).
Method TestSqlCrossCheck()
{
    &sql(SELECT COUNT(*), SUM(CASE WHEN CAST(actualTimeOfArrival AS DATE) <= CAST(committedTimeOfArrival AS DATE) THEN 1 ELSE 0 END),
                SUM(CASE WHEN CAST(actualTimeOfArrival AS DATE) <= CAST(requestedTimeOfArrival AS DATE) THEN 1 ELSE 0 END),
                SUM(CASE WHEN CAST(committedTimeOfArrival AS DATE) < CAST(requestedTimeOfArrival AS DATE) THEN 1 ELSE 0 END)
         INTO :delivered, :kept, :met, :earlier
         FROM SC_Data.SupplyShipment WHERE actualTimeOfArrival IS NOT NULL)
    do $$$AssertEquals(SQLCODE, 0, "SQL ran")
    do $$$AssertEquals(+delivered, 1667, "SQL: 1,667 delivered")
    do $$$AssertEquals(+kept, 994, "SQL: 994 by the committed date")
    do $$$AssertEquals(+met, 1381, "SQL: 1,381 by the requested date")
    do $$$AssertEquals(+earlier, 958, "SQL: 958 commitments were earlier than the date we asked for")
}

/// Per supplier: Golden Oven Bakery misses both; North Pole Confections breaks its promises but meets our need.
Method TestBySupplier()
{
    set kept = ..BySupplier("SupplierOnTimeDelivery"), need = ..BySupplier("SupplierNeedDateMet")
    do $$$AssertEquals(kept.%Size(), 6, "six suppliers")
    do $$$AssertEquals(..Counts(kept, "Golden Oven Bakery"), "165/292", "Golden Oven Bakery kept 165 of 292 promises")
    do $$$AssertEquals(..Counts(need, "Golden Oven Bakery"), "186/292", "Golden Oven Bakery met our need 186 of 292 times")
    do $$$AssertEquals(..Counts(kept, "North Pole Confections"), "169/304", "North Pole Confections kept 169 of 304 promises")
    do $$$AssertEquals(..Counts(need, "North Pole Confections"), "287/304", "North Pole Confections met our need 287 of 304 times")
    set k = 0, n = 0, it = kept.%GetIterator()
    while it.%GetNext(, .r) { set k = k + r.details.rawValue }
    set it = need.%GetIterator()
    while it.%GetNext(, .r) { set n = n + r.details.rawValue }
    do $$$AssertEquals(k, 994, "supplier rows add up to 994")
    do $$$AssertEquals(n, 1381, "supplier rows add up to 1,381")
}

/// The carrier and week breakdowns answer (the week one needs the delivered-only cube) and add up.
Method TestCarrierAndWeek()
{
    for kpi = "SupplierOnTimeDelivery", "SupplierNeedDateMet" {
        for dim = "carrier", "week" {
            set vals = ##class(CrunchCo.API.Monday).KpiValues(kpi, dim)
            do $$$AssertTrue($isobject(vals) && (vals.%Size() > 1), kpi_" by "_dim_" answers with rows")
            continue:'$isobject(vals)
            set raw = 0, base = 0, it = vals.%GetIterator()
            while it.%GetNext(, .r) { set raw = raw + r.details.rawValue, base = base + r.details.baseValue }
            do $$$AssertEquals(base, 1667, kpi_" by "_dim_": bases add up to 1,667")
            do $$$AssertEquals(raw, $select(kpi = "SupplierOnTimeDelivery": 994, 1: 1381), kpi_" by "_dim_": on-time counts add up")
        }
    }
}

/// "Do this first": the promise KPI decides who gets a call, the need KPI how urgent it is.
Method TestCallList()
{
    set m = {"kpis":(##class(CrunchCo.API.Monday).Kpis()), "suppliers":(##class(CrunchCo.API.Monday).Suppliers())}
    set calls = [], grouped = ""
    set it = ##class(CrunchCo.API.Monday).SupplierActions(m).%GetIterator()
    while it.%GetNext(, .a) {
        if a.supplier '= "" { do calls.%Push(a.supplier) } elseif $isobject(a.items) { set grouped = a }
    }
    do $$$AssertEquals(calls.%ToJSON(), "[""Golden Oven Bakery"",""Prairie Crunch Snacks""]", "one call each for the two that miss both, worst promise-keeper first: "_calls.%ToJSON())
    do $$$AssertTrue($isobject(grouped) && (grouped.items.%Size() = 4), "the other four (below 80% on promises, fine on our need) are asked for dates they can keep")
    do:$isobject(grouped) $$$AssertTrue(grouped.items.%Get(0) [ "North Pole Confections", "worst promise-keeper first in that list: "_grouped.items.%Get(0))
}

/// The two "late truck" counts the dashboard shows reconcile: 27 in transit past the date WE asked for
/// (header KPI InboundShipmentsLate), 23 past the date the SUPPLIER promised (the whom-to-call count), 19
/// both. Checked three ways: the live Util rule (Monday.LateTrucks), the SCO cube (the KPI value and the
/// per-supplier sum), and plain SQL on the source table.
Method TestLateTrucksReconcile()
{
    set lt = ##class(CrunchCo.API.Monday).LateTrucks()
    do $$$AssertEquals(lt.pastNeedDate, 27, "27 in transit past the date we asked for (our PO requested date)")
    do $$$AssertEquals(lt.pastPromise, 23, "23 in transit past the date the supplier committed to")
    do $$$AssertEquals(lt.both, 19, "19 are late by both measures")
    do $$$AssertEquals(lt.needOnly, 8, "8 late to us but still within the supplier's promise")
    do $$$AssertEquals(lt.promiseOnly, 4, "4 past the promise but within the date we asked for")
    do $$$AssertEquals(lt.pastNeedDate, lt.both + lt.needOnly, "27 = 19 both + 8 need-only")
    do $$$AssertEquals(lt.pastPromise, lt.both + lt.promiseOnly, "23 = 19 both + 4 promise-only")
    // cross-check against the SCO cube, computed a different way: the header issue KPI and the per-supplier sum
    do $$$AssertEquals(..Total("InboundShipmentsLate").value, 27, "header KPI InboundShipmentsLate is also 27")
    set willMiss = 0, it = ##class(CrunchCo.API.Monday).Suppliers().%GetIterator()
    while it.%GetNext(, .s) { set willMiss = willMiss + s.willMissPromise }
    do $$$AssertEquals(willMiss, 23, "the per-supplier whom-to-call counts add up to 23")
    // independent SQL on the source table (dates compared directly)
    &sql(SELECT COUNT(*) INTO :np FROM SC_Data.SupplyShipment WHERE actualTimeOfArrival IS NULL AND CAST(estimatedTimeOfArrival AS DATE) > CAST(committedTimeOfArrival AS DATE))
    do $$$AssertEquals(+np, 23, "SQL: 23 in transit with an ETA after the committed date")
    &sql(SELECT COUNT(*) INTO :nn FROM SC_Data.SupplyShipment s WHERE s.actualTimeOfArrival IS NULL AND CAST(s.estimatedTimeOfArrival AS DATE) > (SELECT MIN(CAST(po.requestedDeliveryDate AS DATE)) FROM SC_Data.SupplyShipmentLine l JOIN SC_Data.PurchaseOrder po ON po.uid = l.purchaseOrderId WHERE l.supplyShipmentId = s.uid))
    do $$$AssertEquals(+nn, 27, "SQL: 27 in transit with an ETA after the earliest PO requested date")
}

ClassMethod Total(kpi As %String) As %DynamicObject
{
    set vals = ##class(CrunchCo.API.Monday).KpiValues(kpi)
    quit $select($isobject(vals) && vals.%Size(): vals.%Get(0), 1: {"details":{}})
}

ClassMethod BySupplier(kpi As %String) As %DynamicArray
{
    set vals = ##class(CrunchCo.API.Monday).KpiValues(kpi, "supplier")
    quit $select($isobject(vals): vals, 1: [])
}

ClassMethod Counts(rows As %DynamicArray, supplier As %String) As %String
{
    set it = rows.%GetIterator()
    while it.%GetNext(, .r) { if r.label = supplier return r.details.rawValue_"/"_r.details.baseValue }
    quit "(missing)"
}

}
