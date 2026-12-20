/// Builds the "Monday morning" view: SCO Business KPI values, the ranked to-do list and the
/// detail tables behind each tile. Everything is evaluated as of CrunchCo.Config.AsOf().
Class CrunchCo.API.Monday
{

/// KPI name -> direction ("up" = higher is better) and unit.
Parameter KPIS = "SupplierOnTimeDelivery:up:%,SupplierNeedDateMet:up:%,ExpiringInventoryPct:down:%,LateSalesOrders:down:orders,InboundShipmentsLate:down:shipments,RevenueByProduct:none:USD,WarehouseDampRisk:down:%,IntegrationErrors:down:errors";

ClassMethod Build() As %DynamicObject
{
    set asOfH = ##class(CrunchCo.Config).AsOfH()
    set out = {"asOf":($zdate(asOfH, 3)), "asOfLabel":($zdate(asOfH, 11)_" "_$zdate(asOfH, 2)), "shipCutoff":(##class(CrunchCo.Config).ShipCutoff()), "minShelfLifeDays":(+##class(CrunchCo.Config).Get("minShelfDays")), "warehouse":(##class(CrunchCo.Config).Get("warehouse"))}
    do ##class(CrunchCo.BI.Util).RefreshIntegrationCube()
    set out.kpis = ..Kpis()
    set out.suppliers = ..Suppliers()
    set out.lateTrucks = ..LateTrucks()
    set out.supplierWeeks = ..SupplierWeeks()
    set out.revenue = ..KpiBreakdown("RevenueByProduct", "product")
    set out.lateOrders = ..LateOrders(asOfH)
    set out.inventory = ..Inventory(asOfH)
    set out.humidity = ..Humidity()
    set out.issues = ..IssueSummary()
    set out.integration = ..Integration()
    set out.actions = ..Actions(out)
    quit out
}

/// Value of one SCO Business KPI through the SCO KPI API implementation (the same code the
/// /api/SC/scbi/v1/kpi/values endpoint runs). Returns the "values" array, or "" on error.
ClassMethod KpiValues(name As %String, expand As %String = "") As %DynamicArray
{
    new %request
    set %request = ##class(%CSP.Request).%New()
    if expand '= "" set %request.Data("expandDimension", 1) = expand
    // GetKpiValue writes a zwrite dump of %request to the current device (seen on SCO 1.7.3);
    // send that to the null device so it cannot corrupt our JSON response.
    set io = $io, null = ##class(%Device).GetNullDevice()
    open null use null
    try {
        set r = ##class(SC.Core.API.KPI.KpiApiImpl).GetKpiValue(name)
        set vals = $select($isobject(r) && r.%IsDefined("values"): r.values, 1: "")
    } catch {
        set vals = ""
    }
    use io close null
    quit vals
}

ClassMethod Kpis() As %DynamicArray
{
    set out = []
    for i=1:1:$length(..#KPIS, ",") {
        set spec = $piece(..#KPIS, ",", i), name = $piece(spec, ":", 1), dir = $piece(spec, ":", 2), unit = $piece(spec, ":", 3)
        set def = ##class(SC.Core.API.KPI.KpiApiImpl).GetKpiDefinitionByName(name)
        continue:'$isobject(def)
        set vals = ..KpiValues(name)
        set v = $select($isobject(vals) && (vals.%Size() > 0): vals.%Get(0), 1: "")
        set k = {"name":(name), "label":(def.label), "unit":(unit), "direction":(dir), "watching":(def.watchingThreshold), "warning":(def.warningThreshold), "issueKpi":(''def.issueKpi)}
        if $isobject(v) {
            set k.value = v.value
            if $isobject(v.details) set k.details = v.details
        } else {
            do k.%Set("value", "", "null")
        }
        set k.status = ..Rag(k.value, dir, def.watchingThreshold, def.warningThreshold)
        do out.%Push(k)
    }
    quit out
}

/// green / amber / red from SCO watching and warning thresholds.
ClassMethod Rag(value, dir As %String, watching, warning) As %String
{
    quit:(value="")||(dir="none")||(watching="") "neutral"
    if dir = "up" quit $select(value < warning: "red", value < watching: "amber", 1: "green")
    quit $select(value >= warning: "red", value >= watching: "amber", 1: "green")
}

ClassMethod KpiBreakdown(name As %String, dim As %String) As %DynamicArray
{
    set vals = ..KpiValues(name, dim)
    quit $select($isobject(vals): vals, 1: [])
}

/// Per supplier, both on-time measures from their SCO KPI breakdowns:
///  kept its promise (SupplierOnTimeDelivery, vs the committed date) and met our need
///  (SupplierNeedDateMet, vs the PO requested date), plus shipments on the road that will miss
///  their committed date (cube CrunchCoSupplierDelivery) and that will arrive after the date we
///  asked for (issue KPI InboundShipmentsLate).
ClassMethod Suppliers() As %DynamicArray
{
    set lateBy = ..ByLabel(..KpiBreakdown("InboundShipmentsLate", "supplier"), 1)
    set needBy = ..ByLabel(..KpiBreakdown("SupplierNeedDateMet", "supplier"))
    set willMiss = ..WillMissPromise()
    set out = []
    set it = ..KpiBreakdown("SupplierOnTimeDelivery", "supplier").%GetIterator()
    while it.%GetNext(, .r) {
        set n = needBy.%Get(r.label)
        set row = {"supplier":(r.label), "keptPct":(r.value), "needPct":($select($isobject(n): n.value, 1: "")), "willMissPromise":(+willMiss.%Get(r.label)), "lateInTransit":(+lateBy.%Get(r.label))}
        if $isobject(r.details) set row.kept = r.details.rawValue, row.delivered = r.details.baseValue
        if $isobject(n) && $isobject(n.details) set row.needMet = n.details.rawValue
        // one decimal from SCO's own counts (the KPI value itself is rounded to a whole percent)
        set row.keptPct1 = row.keptPct, row.needPct1 = row.needPct
        set:+row.delivered row.keptPct1 = +$fnumber(row.kept * 100 / row.delivered, "", 1)
        set:+row.delivered&&(row.needMet'="") row.needPct1 = +$fnumber(row.needMet * 100 / row.delivered, "", 1)
        do out.%Push(row)
    }
    quit out
}

/// Both supplier measures by delivery week (SCO KPI breakdowns), oldest week first.
ClassMethod SupplierWeeks() As %DynamicArray
{
    set needBy = ..ByLabel(..KpiBreakdown("SupplierNeedDateMet", "week"))
    set out = [], it = ..KpiBreakdown("SupplierOnTimeDelivery", "week").%GetIterator()
    while it.%GetNext(, .r) {
        set n = needBy.%Get(r.label)
        do out.%Push({"week":(r.label), "keptPct":(r.value), "needPct":($select($isobject(n): n.value, 1: "")), "kept":($select($isobject(r.details): r.details.rawValue, 1: "")), "delivered":($select($isobject(r.details): r.details.baseValue, 1: ""))})
    }
    quit out
}

/// label -> row (or value when valueOnly) of a KPI breakdown.
ClassMethod ByLabel(rows As %DynamicArray, valueOnly As %Boolean = 0) As %DynamicObject
{
    set o = {}, it = rows.%GetIterator()
    while it.%GetNext(, .r) { do o.%Set(r.label, $select(valueOnly: r.value, 1: r)) }
    quit o
}

/// Reconciles the two "late truck" counts the dashboard shows, from the same in-transit shipments and the
/// same rules the SCO KPIs use (CrunchCo.BI.Util), computed live so the two definitions can never drift:
///  pastNeedDate  = ETA after the date WE asked for (the PO requested date). This is the header KPI
///                  InboundShipmentsLate (cube status "In transit - late", NeedStatus).
///  pastPromise   = ETA after the date the SUPPLIER committed to. This is the "whom to call" count
///                  (cube status "In transit - will miss", PromiseStatus; sum of suppliers.willMissPromise).
///  both / needOnly / promiseOnly split the two: the counts differ because our requested date and the
///  supplier's committed date are rarely the same day.
ClassMethod LateTrucks() As %DynamicObject
{
    set needLate = 0, promiseMiss = 0, both = 0
    set rs = ##class(%SQL.Statement).%ExecDirect(, "SELECT uid FROM SC_Data.SupplyShipment WHERE actualTimeOfArrival IS NULL")
    while rs.%Next() {
        set u = rs.%Get("uid")
        set nl = (##class(CrunchCo.BI.Util).ShipmentOTDStatus(u) = "In transit - late")
        set pm = (##class(CrunchCo.BI.Util).ShipmentPromiseStatus(u) = "In transit - will miss")
        set:nl needLate = needLate + 1
        set:pm promiseMiss = promiseMiss + 1
        set:nl&&pm both = both + 1
    }
    quit {"pastNeedDate":(needLate), "pastPromise":(promiseMiss), "both":(both), "needOnly":(needLate - both), "promiseOnly":(promiseMiss - both)}
}

/// Supplier name -> shipments in transit whose ETA is after the date the supplier committed to
/// (cube CrunchCoSupplierDelivery, promise status "In transit - will miss").
ClassMethod WillMissPromise() As %DynamicObject
{
    set o = {}
    try {
        set rs = ##class(%DeepSee.ResultSet).%ExecuteDirect("SELECT {[promise].[H1].[status].&[In transit - will miss]} ON 0, NON EMPTY [supplier].[H1].[name].Members ON 1 FROM [CrunchCoSupplierDelivery]")
        for r=1:1:rs.%GetRowCount() {
            kill names
            do rs.%GetOrdinalLabel(.names, 2, r)
            do o.%Set($get(names(1)), +rs.%GetOrdinalValue(1, r))
        }
    } catch {}
    quit o
}

/// Late store orders: counts by late status (SCO KPI breakdown) + the oldest overdue orders.
ClassMethod LateOrders(asOfH As %Integer) As %DynamicObject
{
    set out = {"byStatus":(..NonZero(..KpiBreakdown("LateSalesOrders", "lateStatus"))), "byStore":(..NonZero(..KpiBreakdown("LateSalesOrders", "store"))), "overdue":[]}
    set asOf = $zdate(asOfH, 3)
    set rs = ##class(%SQL.Statement).%ExecDirect(, "SELECT TOP 8 o.uid, o.customerId, c.name AS store, o.orderStatus, o.committedShipDate, o.committedDeliveryDate, o.orderValue FROM SC_Data.SalesOrder o LEFT JOIN SC_Data.Customer c ON c.uid = o.customerId WHERE o.orderStatus IN ('Open','PartialShip') AND o.committedShipDate < ? ORDER BY o.committedShipDate, o.orderValue DESC", asOf)
    while rs.%Next() {
        do out.overdue.%Push({"order":(rs.uid), "store":(rs.store), "status":(rs.orderStatus), "committedShip":($extract(rs.committedShipDate, 1, 10)), "committedDelivery":($extract(rs.committedDeliveryDate, 1, 10)), "daysOverdue":(asOfH - ##class(CrunchCo.BI.Util).DayOf(rs.committedShipDate)), "value":(+rs.orderValue)})
    }
    &sql(SELECT COUNT(*), SUM(orderValue), MIN(committedShipDate) INTO :n, :v, :oldest FROM SC_Data.SalesOrder WHERE orderStatus IN ('Open','PartialShip') AND committedShipDate < :asOf)
    set out.overdueCount = +$get(n), out.overdueValue = +$get(v), out.oldestCommittedShip = $extract($get(oldest), 1, 10)
    set out.inTransitLateCount = 0, it = out.byStatus.%GetIterator()
    while it.%GetNext(, .r) { if r.label = "Late - in transit" set out.inTransitLateCount = r.value }
    quit out
}

/// Inventory per item: shippable / too-soon / expired quantities, value at risk, min stock.
ClassMethod Inventory(asOfH As %Integer) As %DynamicObject
{
    set asOf = $zdate(asOfH, 3), cutoff = ##class(CrunchCo.Config).ShipCutoff(), wh = ##class(CrunchCo.Config).Get("warehouse")
    set items = []
    set tot = {"expired":0, "tooSoon":0, "shippable":0, "expiredValue":0, "tooSoonValue":0}
    set sql = "SELECT p.uid AS item, %EXACT(p.name) AS name, %EXACT(p.productCategory) AS category, "_
        "SUM(CASE WHEN i.expirationDate < ? THEN i.quantity ELSE 0 END) AS expired, "_
        "SUM(CASE WHEN i.expirationDate >= ? AND i.expirationDate < ? THEN i.quantity ELSE 0 END) AS tooSoon, "_
        "SUM(CASE WHEN i.expirationDate >= ? OR i.expirationDate IS NULL THEN i.quantity ELSE 0 END) AS shippable, "_
        "MIN(CASE WHEN i.expirationDate >= ? THEN i.expirationDate END) AS nextGoodExpiry, "_
        "(SELECT MAX(t.quantityLowerThreshold) FROM SC_Data.InventoryThreshold t WHERE t.productId = p.uid AND t.siteLocationId = ?) AS minStock "_
        "FROM SC_Data.Product p LEFT JOIN SC_Data.ProductInventory i ON i.productId = p.uid AND i.siteLocationId = ? AND i.quantity > 0 "_
        "WHERE p.type = 'Part' GROUP BY p.uid, %EXACT(p.name), %EXACT(p.productCategory) ORDER BY p.uid"
    set rs = ##class(%SQL.Statement).%ExecDirect(, sql, asOf, asOf, cutoff, cutoff, cutoff, wh, wh)
    while rs.%Next() {
        set cost = ##class(CrunchCo.BI.Util).UnitCost(rs.item)
        set inbound = ..Inbound(rs.item)
        set row = {"item":(rs.item), "name":(rs.name), "category":(rs.category), "expired":(+rs.expired), "tooSoon":(+rs.tooSoon), "shippable":(+rs.shippable), "unitCost":(cost), "valueAtRisk":($fnumber((rs.expired + rs.tooSoon) * cost, "", 0)), "minStock":(+rs.minStock), "nextGoodExpiry":($extract(rs.nextGoodExpiry, 1, 10)), "inboundInTransit":(inbound.quantity), "inboundNextEta":(inbound.nextEta)}
        set row.belowMin = (row.minStock > 0) && (row.shippable < row.minStock)
        do items.%Push(row)
        set tot.expired = tot.expired + rs.expired, tot.tooSoon = tot.tooSoon + rs.tooSoon, tot.shippable = tot.shippable + rs.shippable
        set tot.expiredValue = tot.expiredValue + (rs.expired * cost), tot.tooSoonValue = tot.tooSoonValue + (rs.tooSoon * cost)
    }
    set tot.expiredValue = +$fnumber(tot.expiredValue, "", 0), tot.tooSoonValue = +$fnumber(tot.tooSoonValue, "", 0)
    &sql(SELECT COUNT(*) INTO :lotsExpired FROM SC_Data.ProductInventory WHERE expirationDate < :asOf AND quantity > 0)
    set tot.expiredLots = +$get(lotsExpired)
    quit {"totals":(tot), "items":(items), "byBucket":(..KpiBreakdown("ExpiringInventoryPct", "bucket"))}
}

/// Units of a part on supply shipments still in transit, and the earliest ETA.
ClassMethod Inbound(item As %String) As %DynamicObject
{
    &sql(SELECT SUM(l.quantityShipped), MIN(s.estimatedTimeOfArrival) INTO :q, :eta FROM SC_Data.SupplyShipmentLine l JOIN SC_Data.SupplyShipment s ON s.uid = l.supplyShipmentId WHERE l.productId = :item AND s.actualTimeOfArrival IS NULL)
    quit {"quantity":(+$get(q)), "nextEta":($extract($get(eta), 1, 16))}
}

/// Last weather fetch, the next-48 h hourly series and open humidity issues.
ClassMethod Humidity() As %DynamicObject
{
    set last = $get(^CrunchCo.Humidity("lastFetch"))
    set mode = ##class(CrunchCo.Config).WeatherMode()
    set out = {"mode":(mode), "demoClock":(##class(CrunchCo.Config).Get("demoClock")), "fetchedAt":($listget(last, 1)), "source":($listget(last, 2)), "threshold":(+##class(CrunchCo.Config).Get("humidityThreshold")), "severe":(+##class(CrunchCo.Config).Get("humiditySevere")), "dockTempC":(+##class(CrunchCo.Config).Get("dockTempC")), "hours":[], "openIssues":[]}
    if out.fetchedAt '= "" {
        set nowTs = $translate(out.fetchedAt, "T", " ")_":00", h = $zdatetimeh(nowTs, 3)
        set fromTs = $zdatetime(($piece(h, ",") - 1)_","_$piece(h, ",", 2), 3), toTs = $zdatetime(($piece(h, ",") + 2)_","_$piece(h, ",", 2), 3)
        set rs = ##class(%SQL.Statement).%ExecDirect(, "SELECT readingTime, outdoorTempC, outdoorRH, dewPointC, dockRH, isForecast FROM CrunchCo_Data.HumidityReading WHERE locationId = ? AND source = ? AND readingTime >= ? AND readingTime <= ? ORDER BY readingTime", ##class(CrunchCo.Config).Get("warehouse"), out.source, fromTs, toTs)
        set peak = 0
        while rs.%Next() {
            do out.hours.%Push({"t":($extract(rs.readingTime, 1, 16)), "tempC":(+rs.outdoorTempC), "outdoorRH":(+rs.outdoorRH), "dewPointC":(+rs.dewPointC), "dockRH":(+rs.dockRH), "forecast":(+rs.isForecast)})
            if rs.isForecast && (rs.dockRH > peak) set peak = +rs.dockRH
        }
        set out.peakNext48h = peak
    }
    set rs = ##class(%SQL.Statement).%ExecDirect(, "SELECT uid, description, severity, urgency, issueData, recordCreatedTime FROM SC_Data.Issue WHERE issueCategory = 'Humidity' AND status = 'open' ORDER BY severity DESC, uid")
    while rs.%Next() {
        set d = {}
        try { set d = {}.%FromJSON(rs.issueData) } catch {}
        do out.openIssues.%Push({"uid":(rs.uid), "description":(rs.description), "severity":(+rs.severity), "urgency":(+rs.urgency), "start":(d.start), "end":(d.end), "peakDockRH":(d.peakDockRH), "hours":(d.hours)})
    }
    quit out
}

/// Production health for the last 24 hours (real time, not the as-of date): errors, warnings and
/// alerts from the event log grouped by item and error signature, and message counts.
/// The same grouping as cube CrunchCoIntegrationEvents / KPI IntegrationErrors (idea DPI-I-772).
ClassMethod Integration(hours As %Integer = 24) As %DynamicObject
{
    set now = $ztimestamp, since = $zdatetime(($piece(now, ",") - (hours \ 24))_","_($piece(now, ",", 2) \ 1), 3)
    set out = {"windowHours":(hours), "since":(since_"Z"), "errors":0, "warnings":0, "alerts":0, "groups":[], "messages":{"total":0, "errors":0}, "items":0}
    set rs = ##class(%SQL.Statement).%ExecDirect(, "SELECT TOP 5000 ConfigName, Type, Text, TimeLogged FROM Ens_Util.Log WHERE Type IN (2,3,6) AND TimeLogged >= ? ORDER BY ID DESC", since)
    while rs.%Next() {
        set sev = ##class(CrunchCo.BI.Util).LogSeverity(rs.Type), item = $select(rs.ConfigName = "": "(no item)", 1: rs.ConfigName)
        set sig = ##class(CrunchCo.BI.Util).ErrorSignature(rs.Text)
        if sev = "Error" { set out.errors = out.errors + 1 } elseif sev = "Warning" { set out.warnings = out.warnings + 1 } else { set out.alerts = out.alerts + 1 }
        set k = $listbuild(sev, item, sig)
        if '$data(g(k)) set g(k) = $listbuild(0, rs.TimeLogged, $extract(rs.Text, 1, 300))
        set $list(g(k), 1) = $list(g(k), 1) + 1
    }
    // biggest groups first, errors before warnings
    set k = "" for { set k = $order(g(k)) quit:k=""  set rank($select($list(k, 1) = "Error": 0, $list(k, 1) = "Alert": 1, 1: 2), -$list(g(k), 1), k) = "" }
    set a = "" for { set a = $order(rank(a)) quit:a=""  set b = "" for { set b = $order(rank(a, b)) quit:b=""  set k = "" for { set k = $order(rank(a, b, k)) quit:k=""
        quit:out.groups.%Size()>=8
        do out.groups.%Push({"severity":($list(k, 1)), "item":($list(k, 2)), "signature":($list(k, 3)), "count":(+$list(g(k), 1)), "lastLogged":($list(g(k), 2)_"Z"), "example":($list(g(k), 3))})
    } } }
    set rs = ##class(%SQL.Statement).%ExecDirect(, "SELECT COUNT(*) AS n, SUM(CASE WHEN IsError = 1 THEN 1 ELSE 0 END) AS e, COUNT(DISTINCT TargetConfigName) AS i FROM Ens.MessageHeader WHERE TimeCreated >= ?", since)
    if rs.%Next() set out.messages.total = +rs.n, out.messages.errors = +rs.e, out.items = +rs.i
    quit out
}

/// Open SCO issues grouped by what raised them.
ClassMethod IssueSummary() As %DynamicObject
{
    set out = {"open":0, "byTrigger":[]}
    set rs = ##class(%SQL.Statement).%ExecDirect(, "SELECT %EXACT(triggerObjectId) AS trig, %EXACT(triggerType) AS tt, COUNT(*) AS n, MAX(severity) AS sev FROM SC_Data.Issue WHERE status = 'open' GROUP BY triggerObjectId, triggerType ORDER BY 3 DESC")
    while rs.%Next() {
        do out.byTrigger.%Push({"trigger":(rs.trig), "type":(rs.tt), "open":(+rs.n), "maxSeverity":(+rs.sev)})
        set out.open = out.open + rs.n
    }
    quit out
}

/// The ranked "do this first" list. Each action: {rank, score, area, title, detail, link}.
ClassMethod Actions(m As %DynamicObject) As %DynamicArray
{
    set list = []
    // 1. damp air at the docks (from SCO humidity issues): upcoming or ongoing first, past spells = inspect
    set sens = 0, it2 = m.inventory.items.%GetIterator()
    while it2.%GetNext(, .row) { if (row.category = "Candy") || (row.category = "Cookies") set sens = sens + row.shippable + row.tooSoon }
    set nowTs = $translate(m.humidity.fetchedAt, "T", " ")_":00"
    set it = m.humidity.openIssues.%GetIterator()
    while it.%GetNext(, .iss) {
        set when = ##class(CrunchCo.Humidity.Issues).Short(iss.start)_" to "_##class(CrunchCo.Humidity.Issues).Short(iss.end)
        if (m.humidity.fetchedAt '= "") && (nowTs ] iss.end) {
            do list.%Push({"score":(65 + iss.severity), "area":"humidity", "severity":(iss.severity),
                "title":("Check the dock zone after the damp spell of "_when),
                "detail":("Estimated "_iss.peakDockRH_"% RH at the docks. Check cookies and candy canes stored near the doors for softness or stickiness, then close SCO issue "_iss.uid_"."),
                "link":"#humidity", "cost":(..Cost("Humidity", m, iss, 1)),
                "act":{"kind":"closeIssue", "issueId":(iss.uid), "label":"Dock checked: close the SCO issue", "note":"Dock zone checked after the damp spell: cookies and candy canes near the doors are fine."}})
        } else {
            do list.%Push({"score":($select(iss.severity >= 3: 100, 1: 85) + iss.urgency), "area":"humidity", "severity":(iss.severity),
                "title":("Damp air at the docks "_when_" (est. "_iss.peakDockRH_"% RH)"),
                "detail":("Keep dock doors shut, move cookies and candy canes ("_$fnumber(sens, ",")_" units in stock) away from the doors and run the dehumidifier. SCO issue "_iss.uid_"."),
                "link":"#humidity", "cost":(..Cost("Humidity", m, iss, 0)),
                "act":{"kind":"closeIssue", "issueId":(iss.uid), "label":"Done: close the SCO issue", "note":"Dock doors kept shut, cookies and candy canes moved away from the doors, dehumidifier on."}})
        }
    }
    // 2. overdue store orders
    if m.lateOrders.overdueCount > 0 {
        do list.%Push({"score":90, "area":"orders", "severity":3,
            "title":("Ship "_m.lateOrders.overdueCount_" overdue store orders ($"_$fnumber(m.lateOrders.overdueValue, ",", 0)_")"),
            "detail":("They missed the ship date we committed to (oldest: "_..D(m.lateOrders.oldestCommittedShip)_"). Pack them first, using the lot the FEFO API picks for each item."),
            "link":"#orders", "cost":(..Cost("Orders", m))})
    }
    // 3. shippable stock below minimum, one action listing the items (worst first)
    set short = [], worst = 2
    set it = m.inventory.items.%GetIterator()
    while it.%GetNext(, .row) {
        continue:'row.belowMin
        set ratio = row.shippable / row.minStock
        set eta = $extract(row.inboundNextEta, 1, 10)
        set inb = $select(row.inboundInTransit > 0: $fnumber(row.inboundInTransit, ",")_" on the way, ETA "_..D(eta)_$select(eta ] m.asOf: "", eta = m.asOf: "", 1: " (overdue)"), 1: "nothing on the way")
        do short.%Push({"ratio":(ratio), "text":(row.name_": "_$fnumber(row.shippable, ",")_" shippable / min "_$fnumber(row.minStock, ",")_" "_$char(183)_" "_inb), "overdue":(eta '= "" && (m.asOf ] eta))})
        if ratio < worst set worst = ratio, worstName = row.name
    }
    if short.%Size() {
        // a draft purchase order per short item, as Actions.DraftPurchaseOrder would create it
        set drafts = [], existing = ##class(CrunchCo.API.Actions).Drafts(), it = m.inventory.items.%GetIterator()
        while it.%GetNext(, .row) {
            continue:'row.belowMin
            set p = ##class(CrunchCo.API.Actions).DraftProposal(row.item, m)
            continue:'$isobject(p)
            set d = {"kind":"draftPO", "item":(row.item), "name":(row.name), "quantity":(p.quantity), "supplier":(p.supplier), "supplierKeptPct":(p.supplierKeptPct), "requestedDelivery":(p.requestedDelivery), "value":(p.value), "uid":(p.uid),
                     "verdict":(p.verdict), "recheck":(p.recheck)}
            set e = existing.%Get(row.item)
            if $isobject(e) set d.existing = e
            do drafts.%Push(d)
        }
        set items = [], n = short.%Size(), anyOverdue = 0
        for i=0:1:n-1 { set k(short.%Get(i).ratio, i) = short.%Get(i).text  set:short.%Get(i).overdue anyOverdue = 1 }
        set r = "" for { set r = $order(k(r)) quit:r=""  set i = "" for { set i = $order(k(r, i)) quit:i=""  do items.%Push(k(r, i)) } }
        do list.%Push({"score":(80 + $select(worst < 0.25: 5, 1: 0)), "area":"stock", "severity":2,
            "title":(n_" item"_$select(n > 1: "s", 1: "")_" below minimum stock, worst: "_worstName),
            "detail":($select(anyOverdue: "Inbound trucks are past their ETA: check receiving first, then chase the carriers.", 1: "Expedite the inbound shipments.")),
            "items":(items), "drafts":(drafts), "link":"#stock", "cost":(..Cost("Stock", m))})
    }
    // 4. supplier calls (see SupplierActions)
    set it = ..SupplierActions(m).%GetIterator()
    while it.%GetNext(, .a) { do list.%Push(a) }
    // 5. expired stock on the shelves
    if m.inventory.totals.expired > 0 {
        do list.%Push({"score":60, "area":"expiry", "severity":2,
            "title":("Pull "_$fnumber(m.inventory.totals.expired, ",")_" expired units ("_m.inventory.totals.expiredLots_" lots) off the shelves"),
            "detail":("Quarantine them so nobody packs them by mistake ($"_$fnumber(m.inventory.totals.expiredValue, ",", 0)_" written off)."),
            "link":"#stock", "cost":(..Cost("Expired", m))})
    }
    // 6. stock that can no longer ship
    if m.inventory.totals.tooSoon > 0 {
        set top = "", topQ = 0, it = m.inventory.items.%GetIterator()
        while it.%GetNext(, .row) { if row.tooSoon > topQ set topQ = row.tooSoon, top = row.name }
        do list.%Push({"score":50, "area":"expiry", "severity":1,
            "title":($fnumber(m.inventory.totals.tooSoon, ",")_" units ($"_$fnumber(m.inventory.totals.tooSoonValue, ",", 0)_") expire before "_..D(m.shipCutoff)_" and can't ship"),
            "detail":("Biggest: "_top_" ("_$fnumber(topQ, ",")_"). Sell through local outlets, mark down or donate this week; don't put them in store baskets."),
            "link":"#stock", "cost":(..Cost("TooSoon", m))})
    }
    // 7. store deliveries on the road that will be late
    set inTransit = 0, it = m.lateOrders.byStatus.%GetIterator()
    while it.%GetNext(, .r) { if r.label = "Late - in transit" set inTransit = r.value }
    if inTransit > 0 {
        do list.%Push({"score":40, "area":"orders", "severity":1,
            "title":("Warn stores about "_inTransit_" deliveries that will arrive late"),
            "detail":"Their shipments are on the road with an ETA after the date we committed to.",
            "link":"#orders", "cost":(..Cost("InTransit", m))})
    }
    // production errors (the weather feed and SCO's own items), last 24 h of real time
    set ig = m.integration
    if $isobject(ig) && (ig.errors > 0) {
        set top = ig.groups.%Get(0), feed = 0, it = ig.groups.%GetIterator()
        while it.%GetNext(, .grp) { if (grp.severity = "Error") && ($extract(grp.item, 1, 8) = "CrunchCo") set feed = 1 }
        do list.%Push({"score":(75 + feed), "area":"integration", "severity":($select(feed: 3, 1: 2)),
            "title":($select(feed: "Weather feed failing: ", 1: "Production errors: ")_ig.errors_" error"_$select(ig.errors > 1: "s", 1: "")_" in the last "_ig.windowHours_" h"),
            "detail":("Most frequent: "_top.item_" ("_top.count_"x) "_$extract(top.signature, 1, 90)_$select(feed: ". Humidity alerts use the last good forecast until it is fixed; ask IT to check the connection.", 1: ". Ask IT to look at the production's event log.")),
            "link":"#integration", "cost":(..Cost("Integration", m))})
    }
    // sort by score (descending) and number them
    set sorted = [], n = list.%Size()
    for i=0:1:n-1 { set key(-list.%Get(i).score, i) = "" }
    set s = "", rank = 0
    for { set s = $order(key(s)) quit:s=""  set i = "" for { set i = $order(key(s, i)) quit:i=""  set a = list.%Get(i), rank = rank + 1, a.rank = rank do sorted.%Push(a) } }
    quit sorted
}

/// Supplier calls for "Do this first". "Kept its promise" (SupplierOnTimeDelivery, vs the committed
/// date) leads: every supplier below its warning threshold gets a call, because Sam books dock slots,
/// crews and store baskets on the dates suppliers commit to. "Met our need" (SupplierNeedDateMet, vs the
/// PO requested date) sets how urgent the call is: a supplier that misses both gets its own call, the
/// others are asked together for dates they can keep. m needs m.kpis and m.suppliers.
ClassMethod SupplierActions(m As %DynamicObject) As %DynamicArray
{
    set list = []
    set warn = 80, needWarn = 80
    set it = m.kpis.%GetIterator()
    while it.%GetNext(, .k) { set:k.name="SupplierOnTimeDelivery" warn = k.warning  set:k.name="SupplierNeedDateMet" needWarn = k.warning }
    kill order
    set it = m.suppliers.%GetIterator()
    while it.%GetNext(, .s) { set:(s.keptPct1'="")&&(s.keptPct1<warn) order(+s.keptPct1, s.supplier) = s }
    set promiseOnly = [], groupNames = [], lo = "", hi = "", needLo = "", needHi = ""
    set p = "" for { set p = $order(order(p)) quit:p=""  set nm = "" for { set nm = $order(order(p, nm), 1, s) quit:nm=""
        if (s.needPct1 '= "") && (s.needPct1 < needWarn) {
            do list.%Push({"score":(75 + $normalize((warn - s.keptPct1) / 10, 2)), "area":"suppliers", "severity":3, "supplier":(s.supplier),
                "title":("Call "_s.supplier_": kept "_s.keptPct1_"% of its delivery promises, and only "_s.needPct1_"% came by the date we needed"),
                "detail":($fnumber(s.kept, ",")_" of "_$fnumber(s.delivered, ",")_" deliveries by the date they committed, "_$fnumber(s.needMet, ",")_" by our PO date. "_s.willMissPromise_" shipment"_$select(s.willMissPromise = 1: "", 1: "s")_" on the road will miss the new promise. Ask for dates they can keep, expedite what is late and line up a second source for January."),
                "link":"#suppliers", "cost":(..Cost("Suppliers", m, [(s.supplier)]))})
        } else {
            do groupNames.%Push(s.supplier)
            do promiseOnly.%Push(s.supplier_": kept "_s.keptPct1_"% of promises ("_$fnumber(s.kept, ",")_"/"_$fnumber(s.delivered, ",")_"), met our need "_s.needPct1_"%"_$select(s.willMissPromise: ", "_s.willMissPromise_" on the road will miss", 1: ""))
            set:(lo="")||(s.keptPct1<lo) lo = s.keptPct1  set:(hi="")||(s.keptPct1>hi) hi = s.keptPct1
            set:(needLo="")||(s.needPct1<needLo) needLo = s.needPct1  set:(needHi="")||(s.needPct1>needHi) needHi = s.needPct1
        }
    } }
    if promiseOnly.%Size() {
        set n = promiseOnly.%Size()
        do list.%Push({"score":68, "area":"suppliers", "severity":2,
            "title":("Ask "_n_" supplier"_$select(n > 1: "s", 1: "")_" for delivery dates they can keep (kept "_$select(lo = hi: lo, 1: lo_"-"_hi)_"% of promises)"),
            "detail":("Most of the promises they missed were earlier than the date we asked for, so "_$select(needLo = needHi: needLo, 1: needLo_"-"_needHi)_"% still came by the date we needed. Until their promises improve, plan dock slots on the date we asked for, not the date they promised."),
            "items":(promiseOnly), "link":"#suppliers", "cost":(..Cost("Suppliers", m, groupNames))})
    }
    quit list
}

/// What waiting costs for one entry (CrunchCo.API.Cost), or {"error": ...} if it can't be computed, so a
/// cost problem never takes the dashboard down (the smoke test and unit tests fail on an error instead).
ClassMethod Cost(kind As %String, args...) As %DynamicObject
{
    try {
        set c = $classmethod("CrunchCo.API.Cost", kind, args...)
    } catch ex {
        set c = {"error":("cost not available: "_$extract(ex.DisplayString(), 1, 120))}
    }
    quit c
}

/// Rows with a value other than 0.
ClassMethod NonZero(rows As %DynamicArray) As %DynamicArray
{
    set out = [], it = rows.%GetIterator()
    while it.%GetNext(, .r) { do:+r.value'=0 out.%Push(r) }
    quit out
}

/// "2026-12-04" -> "Dec 4"
ClassMethod D(odbc As %String) As %String
{
    quit:odbc="" ""
    set d = $zdate($zdateh($extract(odbc, 1, 10), 3, , , , , , , ""), 7, , , , , , , "")
    quit:d="" odbc
    quit $piece(d, " ", 1)_" "_(+$piece(d, " ", 2))
}

}
