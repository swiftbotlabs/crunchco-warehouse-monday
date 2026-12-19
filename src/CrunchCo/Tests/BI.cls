/// The SQL views for external BI tools (CrunchCo_BI.SupplierShipment, CrunchCo_BI.WhomToCall) against the app's own
/// numbers: the dashboard model (CrunchCo.API.Monday.Build) and its "Do this first" supplier entries, which are
/// computed by different code. A BI report on these views shows what the Warehouse Monday dashboard shows.
Class CrunchCo.Tests.BI Extends %UnitTest.TestCase
{

/// The pure rules behind the views, with no data access.
Method TestRules()
{
    set c = "CrunchCo.BI.SQL"
    do $$$AssertEquals($classmethod(c, "Action", 56.5, 63.7, 80, 80), "Call now", "both KPIs below the warning: Call now")
    do $$$AssertEquals($classmethod(c, "Action", 55.6, 94.4, 80, 80), "Ask for dates they can keep", "promise below, need above: ask for dates")
    do $$$AssertEquals($classmethod(c, "Action", 79.9, 80, 80, 80), "Ask for dates they can keep", "need exactly at the warning is not below it")
    do $$$AssertEquals($classmethod(c, "Action", 80, 10, 80, 80), "No call", "kept exactly at the warning: no call")
    do $$$AssertEquals($classmethod(c, "Action", "", 10, 80, 80), "No call", "no deliveries yet: no call")
    do $$$AssertEquals($classmethod(c, "Late", 67910, 67908), 2, "arrived 2 days after the target: 2 days late")
    do $$$AssertEquals($classmethod(c, "Late", 67908, 67908), 0, "on the target day: 0")
    do $$$AssertEquals($classmethod(c, "Late", 67905, 67908), 0, "early: 0, not negative")
    do $$$AssertEquals($classmethod(c, "Late", "", 67908), "", "no date: empty, not 0")
}

/// Totals over every shipment equal the dashboard's supplier numbers (994 and 1,381 of 1,667 delivered).
Method TestTotals()
{
    set m = ..Model(), kept = 0, delivered = 0, met = 0, road = 0
    set it = m.suppliers.%GetIterator()
    while it.%GetNext(, .s) { set kept = kept + s.kept, delivered = delivered + s.delivered, met = met + s.needMet, road = road + s.willMissPromise }
    set rs = ..Q("SELECT SUM(Delivered) AS d, SUM(KeptPromise) AS k, SUM(MetNeed) AS n, SUM(LateOnRoad) AS r, COUNT(*) AS c FROM CrunchCo_BI.SupplierShipment")
    do $$$AssertTrue(rs.%Next(), "the shipment view answers")
    do $$$AssertEquals(rs.d, delivered, "delivered: "_rs.d_" in the view, "_delivered_" on the dashboard")
    do $$$AssertEquals(rs.k, kept, "kept its promise: "_rs.k_" in the view, "_kept_" on the dashboard")
    do $$$AssertEquals(rs.n, met, "met our need: "_rs.n_" in the view, "_met_" on the dashboard")
    do $$$AssertEquals(rs.r, road, "late trucks on the road: "_rs.r_" in the view, "_road_" on the dashboard")
    do $$$AssertTrue(rs.c > rs.d, rs.c_" shipments, of which "_rs.d_" delivered (the rest are on the road)")
    set rs = ..Q("SELECT COUNT(*) AS bad FROM CrunchCo_BI.SupplierShipment WHERE (LateVsPromise = 1 AND NOT (DaysLateVsPromise > 0 OR PromiseStatus = 'In transit - will miss')) OR (KeptPromise = 1 AND Delivered = 0) OR (PastNeedDate = 1 AND LateOnRoad = 0)")
    do $$$AssertTrue(rs.%Next() && (rs.bad = 0), "the 0/1 flags agree with the statuses and day counts")
}

/// One row per supplier with the dashboard's counts and percentages, and the dashboard's call rule.
Method TestPerSupplier()
{
    set m = ..Model(), n = 0
    set it = m.suppliers.%GetIterator()
    while it.%GetNext(, .s) {
        set rs = ..Q("SELECT Delivered, KeptPromise, MetNeed, KeptPct, NeedPct, LateTrucksOnRoad, Action FROM CrunchCo_BI.WhomToCall WHERE Supplier = ?", s.supplier)
        do $$$AssertTrue(rs.%Next(), s.supplier_" has a row")
        do $$$AssertEquals(rs.Delivered_"/"_rs.KeptPromise_"/"_rs.MetNeed, s.delivered_"/"_s.kept_"/"_s.needMet, s.supplier_": delivered/kept/met need "_rs.Delivered_"/"_rs.KeptPromise_"/"_rs.MetNeed)
        do $$$AssertEquals(+rs.KeptPct_"/"_+rs.NeedPct, s.keptPct1_"/"_s.needPct1, s.supplier_": kept "_+rs.KeptPct_"%, need "_+rs.NeedPct_"%, as the dashboard")
        do $$$AssertEquals(rs.LateTrucksOnRoad, s.willMissPromise, s.supplier_": "_rs.LateTrucksOnRoad_" late trucks on the road")
        set n = n + 1
    }
    do $$$AssertEquals(n, 6, "6 suppliers checked")
    set rs = ..Q("SELECT COUNT(*) AS c FROM CrunchCo_BI.WhomToCall")
    do $$$AssertTrue(rs.%Next() && (rs.c = 6), "and the view has no other rows")
}

/// The ranking equals "Do this first": the "Call" entries in the dashboard's order with their units and dollars,
/// then the "Ask" group, whose units and (unrounded) dollars add up to the dashboard's entry.
Method TestWhomToCallOrder()
{
    set acts = ##class(CrunchCo.API.Monday).SupplierActions(..Model()), calls = [], ask = ""
    set it = acts.%GetIterator()
    while it.%GetNext(, .a) { if $extract(a.title, 1, 5) = "Call " { do calls.%Push(a) } else { set ask = a } }
    do $$$AssertTrue((calls.%Size() = 2) && $isobject(ask), "the dashboard has 2 'Call' entries and one 'Ask' entry")
    set rs = ..Q("SELECT CallRank, Supplier, Action, UnitsOnLateTrucks, ValueOnLateTrucks FROM CrunchCo_BI.WhomToCall ORDER BY CallRank")
    set i = 0, group = ""
    while rs.%Next() {
        if i < calls.%Size() {
            set a = calls.%Get(i)
            do $$$AssertEquals(rs.Supplier_" | "_rs.Action, a.supplier_" | Call now", "rank "_rs.CallRank_": "_rs.Supplier_", Call now (dashboard: "_a.supplier_")")
            do $$$AssertEquals(rs.UnitsOnLateTrucks_" units $"_rs.ValueOnLateTrucks, a.cost.units_" units $"_a.cost.usd, rs.Supplier_": units and dollars on late trucks equal the dashboard's")
        } else {
            do $$$AssertEquals(rs.Action, "Ask for dates they can keep", "rank "_rs.CallRank_": "_rs.Supplier_", ask for dates")
            set group = group_$listbuild(rs.Supplier)
        }
        set i = i + 1
    }
    do $$$AssertEquals(i, 6, "6 ranks")
    set units = 0, usd = 0
    for j=1:1:$listlength(group) {
        set rs = ..Q("SELECT SUM(Units) AS u, SUM(ValueUSD) AS v FROM CrunchCo_BI.SupplierShipment WHERE LateOnRoad = 1 AND Supplier = ?", $list(group, j))
        do rs.%Next()
        set units = units + rs.u, usd = usd + rs.v
    }
    do $$$AssertEquals(units, ask.cost.units, "the 'Ask' group: "_units_" units on late trucks, as the dashboard")
    do $$$AssertEquals($fnumber(usd, "", 0), ask.cost.usd, "the 'Ask' group: $"_$fnumber(usd, ",", 2)_" rounds to the dashboard's $"_ask.cost.usd)
}

/// The read-only login for BI tools (CrunchCo.Setup.Installer.BIReader): SELECT on the two views and nothing else.
Method TestReader()
{
    if '..ReaderExists() {
        // an IPM install without BI_PASSWORD creates no login (CrunchCo.Setup.Installer.Run): that is the design
        do $$$AssertEquals($system.Util.GetEnviron("BI_PASSWORD"), "", "no bireader login, and none was asked for (BI_PASSWORD not set)")
        quit
    }
    set ok = "3|CrunchCo_BI.SupplierShipment|s,3|CrunchCo_BI.WhomToCall|s"
    set no = "1|SC_Data.Supplier|s,1|SC_Data.SupplyShipment|s,1|SC_Data.Issue|s,1|SC_Data.Issue|u,1|SC_Data.PurchaseOrder|i,"
    set no = no_"1|CrunchCo_Data.ActionLog|s,3|CrunchCo_BI.SupplierShipment|i,3|CrunchCo_BI.WhomToCall|d,9|CrunchCo_BI.KpiWarning|e"
    for i=1:1:$length(ok, ",") { set x = $piece(ok, ",", i)
        do $$$AssertEquals(..Priv("bireader", x), 1, "bireader may "_x) }
    for i=1:1:$length(no, ",") { set x = $piece(no, ",", i)
        do $$$AssertEquals(..Priv("bireader", x), 0, "bireader may not "_x) }
    do $$$AssertEquals(..Priv("superuser", "1|SC_Data.Supplier|s"), 1, "control: the same check says yes for superuser")
    new $namespace
    set $namespace = "%SYS"
    do $$$AssertStatusOK(##class(Security.Users).Get("bireader", .u), "user bireader exists")
    do $$$AssertEquals(u("Roles"), "CrunchCoBIReader", "bireader has one role, CrunchCoBIReader")
    do $$$AssertStatusOK(##class(Security.Roles).Get("CrunchCoBIReader", .r), "role CrunchCoBIReader exists")
    do $$$AssertEquals(r("Resources"), "%DB_ENSLIB:R,%DB_SC:R,%DB_SCSECONDARY:R", "the role can only read the SC databases (no write, no %Native_*)")
}

ClassMethod ReaderExists() As %Boolean
{
    new $namespace
    set $namespace = "%SYS"
    quit ##class(Security.Users).Exists("bireader")
}

/// "type|object|action" through $SYSTEM.SQL.Security.CheckPrivilege in SC.
ClassMethod Priv(user As %String, x As %String) As %Boolean
{
    quit $SYSTEM.SQL.Security.CheckPrivilege(user, $piece(x, "|", 1), $piece(x, "|", 2), $piece(x, "|", 3), "SC")
}

/// Runs a query and fails the test on an SQL error.
Method Q(sql As %String, args...) As %SQL.StatementResult
{
    set rs = ##class(%SQL.Statement).%ExecDirect(, sql, args...)
    do $$$AssertTrue(rs.%SQLCODE >= 0, "SQL ran: "_$extract(sql, 1, 60)_$select(rs.%SQLCODE < 0: " SQLCODE "_rs.%SQLCODE_" "_rs.%Message, 1: ""))
    quit rs
}

ClassMethod Model() As %DynamicObject
{
    if '$data(%CrunchCoBIModel) set %CrunchCoBIModel = ##class(CrunchCo.API.Monday).Build()
    quit %CrunchCoBIModel
}

Method OnAfterAllTests() As %Status
{
    kill %CrunchCoBIModel
    quit $$$OK
}

}
