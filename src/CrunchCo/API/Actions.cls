/// Write-back from "Do this first": Sam's decisions go into SCO through SCO's own API classes.
///   closeIssue          SC.Core.API.KPI.IssueApiImpl.CloseIssue     (= POST /api/SC/scbi/v1/closeissue/{id})
///   draftPurchaseOrder  SC.Core.API.Data.PurchaseOrderApiImpl and PurchaseOrderLineApiImpl
///                       (= POST /api/SC/scdata/v1/purchaseorders and /purchaseorderlines)
/// Both are idempotent: repeating a request returns the existing result instead of a second change.
/// The HTTP guard (POST, JSON, same origin, the CrunchCo_Actions resource, size and rate limits) and
/// the audit trail (CrunchCo.Data.ActionLog) are in CrunchCo.API.Dispatch.
Class CrunchCo.API.Actions
{

/// IRIS resource a user needs (USE) to write back. superuser has it through %All; give other users
/// the role CrunchCoWarehouseLead, which the installer creates.
Parameter RESOURCE = "CrunchCo_Actions";

Parameter ROLE = "CrunchCoWarehouseLead";

/// Longest resolution note we accept. SCO stores 512 characters and, above that, answers "Successfully
/// closed" while the issue stays open, so we stay well below and check the result ourselves.
Parameter MAXNOTE = 400;

/// Draft purchase orders we create carry this prefix and dataSource.
Parameter DRAFTPREFIX = "CC-DRAFT-";

Parameter DATASOURCE = "CrunchCo Warehouse Monday";

/// Close an open SCO issue with a resolution note. body: {"issueId": "...", "note": "..."}.
/// Returns {"result": "closed" | "alreadyClosed", "issue": {...}}.
ClassMethod CloseIssue(body As %DynamicObject) As %DynamicObject
{
    set uid = ..Field(body, "issueId", 1, 128, "BAD_ISSUE_ID", "issueId must be 1-128 of A-Z a-z 0-9 . _ : -")
    if uid '?1.128(1AN,1".",1"_",1":",1"-") do ##class(CrunchCo.API.Error).Throw("400 Bad Request", "BAD_ISSUE_ID", "issueId must be 1-128 of A-Z a-z 0-9 . _ : -")
    set note = ..Field(body, "note", 1, ..#MAXNOTE, "BAD_NOTE", "note is required, 1-"_..#MAXNOTE_" characters")
    if note '= $zstrip(note, "*C") do ##class(CrunchCo.API.Error).Throw("400 Bad Request", "BAD_NOTE", "note must not contain control characters")
    set issue = ##class(SC.Data.Issue).uidIndexOpen(uid)
    if '$isobject(issue) do ##class(CrunchCo.API.Error).Throw("404 Not Found", "ISSUE_NOT_FOUND", "No SCO issue with this id.")
    if issue.status = "closed" quit {"result":"alreadyClosed", "issue":(..IssueView(issue))}
    set comment = note_" (closed by "_$username_" in Warehouse Monday)"
    new %request, %response
    set %request = ##class(%CSP.Request).%New(), %response = ##class(%CSP.Response).%New()
    set r = ..QuietClose(uid, {"comment":(comment)}, .code)
    // don't trust the message: read the issue back (SCO can answer "Success" without saving)
    kill issue
    set issue = ##class(SC.Data.Issue).uidIndexOpen(uid)
    if '$isobject(issue) || (issue.status '= "closed") {
        do ##class(CrunchCo.API.Error).Throw("502 Bad Gateway", "SCO_DID_NOT_CLOSE", "SCO did not close the issue.", {"scoStatus":(+$get(code)), "scoMessage":($select($isobject(r): r.Message, 1: ""))})
    }
    quit {"result":"closed", "issue":(..IssueView(issue)), "via":"SC.Core.API.KPI.IssueApiImpl.CloseIssue"}
}

ClassMethod IssueView(issue As SC.Data.Issue) As %DynamicObject
{
    quit {"uid":(issue.uid), "status":(issue.status), "resolutionType":(issue.resolutionType), "resolutionNote":(issue.resolutionNote), "category":(issue.issueCategory), "trigger":(issue.triggerObjectId), "description":(issue.description)}
}

/// What a draft purchase order for item would be, for an item whose shippable stock is below its minimum:
/// from the supplier that keeps its delivery promises best among those the item was bought from (KPI
/// SupplierOnTimeDelivery), requested after that supplier's usual lead time, for the units still missing to the
/// minimum on that day once the trucks due by then that are not past their ETA have come and the open store
/// orders have taken theirs (Recheck), rounded up to 10. verdict "covered" (quantity 0) when those trucks already
/// fill the gap; "short" otherwise. Returns "" when the item is not below its minimum. m: the Monday model (optional).
ClassMethod DraftProposal(item As %String, m As %DynamicObject = "") As %DynamicObject
{
    set asOfH = ##class(CrunchCo.Config).AsOfH()
    set inv = $select($isobject(m): m.inventory, 1: ##class(CrunchCo.API.Monday).Inventory(asOfH))
    set row = "", it = inv.items.%GetIterator()
    while it.%GetNext(, .r) { if r.item = item set row = r quit }
    quit:'$isobject(row) ""
    quit:'row.belowMin ""
    set gap = row.minStock - row.shippable, qty = ((gap + 9) \ 10) * 10
    // best promise-keeper among the suppliers this item has been bought from
    set sups = $select($isobject(m): m.suppliers, 1: ##class(CrunchCo.API.Monday).Suppliers())
    set best = "", it = sups.%GetIterator()
    while it.%GetNext(, .s) {
        set sid = ..SupplierId(s.supplier)
        continue:sid=""
        &sql(SELECT COUNT(*) INTO :n FROM SC_Data.PurchaseOrderLine l JOIN SC_Data.PurchaseOrder po ON po.uid = l.purchaseOrderId WHERE l.productId = :item AND po.supplierId = :sid)
        continue:'$get(n)
        if '$isobject(best) || (s.keptPct1 > best.keptPct1) set best = s, bestId = sid
    }
    quit:'$isobject(best) ""
    &sql(SELECT AVG(DATEDIFF('dd', orderPlacedDate, requestedDeliveryDate)) INTO :lead FROM SC_Data.PurchaseOrder WHERE supplierId = :bestId)
    set lead = $select(+$get(lead) > 0: $select(lead \ 1 = lead: lead, 1: lead \ 1 + 1), 1: 7)
    set unit = ##class(CrunchCo.BI.Util).UnitCost(item)
    set p = {"uid":(..#DRAFTPREFIX_item_"-"_$translate($zdate(asOfH, 3), "-")), "item":(item), "name":(row.name), "quantity":(qty), "gapToMinimum":(gap),
          "supplierId":(bestId), "supplier":(best.supplier), "supplierKeptPct":(best.keptPct1), "leadDays":(lead),
          "orderDate":($zdate(asOfH, 3)), "requestedDelivery":($zdate(asOfH + lead, 3)), "unitCost":(unit),
          "shippable":(row.shippable), "minStock":(row.minStock), "inboundInTransit":(row.inboundInTransit)}
    set rc = ..Recheck(item, p), p.recheck = rc, p.verdict = rc.verdict
    set p.gapOnRequestDate = $select(rc.verdict = "covered": 0, 1: p.minStock - rc.projectedLow)
    set p.quantity = ((p.gapOnRequestDate + 9) \ 10) * 10, p.value = +$fnumber(p.quantity * unit, "", 2)
    quit p
}

/// Create the draft purchase order (and its one line) for a part below minimum stock.
/// body: {"item": "PART008", "expectQuantity": 360}; expectQuantity (optional) is the quantity the user confirmed.
/// Just before it writes, it builds the proposal again from live data (stock, open orders, trucks by ETA: Recheck)
/// and writes nothing when the trucks on time already fill the gap (409 COVERED_BY_INBOUND) or the quantity is no
/// longer the one confirmed (409 STALE_PROPOSAL, with the fresh proposal to confirm again).
/// Returns {"result": "drafted" | "alreadyDrafted", "purchaseOrder": {...}, "recheck": {...}}.
ClassMethod DraftPurchaseOrder(body As %DynamicObject) As %DynamicObject
{
    set item = ..Field(body, "item", 1, 64, "BAD_ITEM", "item must be 1-64 of A-Z a-z 0-9 . _ -")
    if item '?1.64(1AN,1".",1"_",1"-") do ##class(CrunchCo.API.Error).Throw("400 Bad Request", "BAD_ITEM", "item must be 1-64 of A-Z a-z 0-9 . _ -")
    &sql(SELECT uid, type INTO :canon, :type FROM SC_Data.Product WHERE UPPER(uid) = UPPER(:item))
    if SQLCODE '= 0 do ##class(CrunchCo.API.Error).Throw("404 Not Found", "ITEM_NOT_FOUND", "No product with this id.")
    if type '= "Part" do ##class(CrunchCo.API.Error).Throw("400 Bad Request", "NOT_A_PART", "Purchase orders are for parts; a gift basket is assembled from its parts.")
    set item = canon
    set uid = ..#DRAFTPREFIX_item_"-"_$translate(##class(CrunchCo.Config).AsOf(), "-")
    set existing = ##class(SC.Data.PurchaseOrder).uidIndexOpen(uid)
    if $isobject(existing) quit {"result":"alreadyDrafted", "purchaseOrder":(..POView(uid))}
    set p = ..DraftProposal(item)
    if '$isobject(p) do ##class(CrunchCo.API.Error).Throw("409 Conflict", "NOT_SHORT", "This item is not below its minimum stock, so there is nothing to draft.")
    if p.verdict = "covered" do ##class(CrunchCo.API.Error).Throw("409 Conflict", "COVERED_BY_INBOUND", p.recheck.summary_" Nothing was written.", {"recheck":(p.recheck)})
    set expect = ""
    if $isobject(body) && (body.%GetTypeOf("expectQuantity") '= "unassigned") {
        set expect = body.%Get("expectQuantity")
        if (body.%GetTypeOf("expectQuantity") '= "number") || (expect '? 1.7N) do ##class(CrunchCo.API.Error).Throw("400 Bad Request", "BAD_QUANTITY", "expectQuantity must be a whole number.")
        if +expect '= p.quantity do ##class(CrunchCo.API.Error).Throw("409 Conflict", "STALE_PROPOSAL", "Stock or trucks changed since you looked: the order is now "_p.quantity_", not "_(+expect)_". Nothing was written; confirm the new quantity.", {"proposal":(p)})
    }
    set iso = "T00:00:00Z"
    set po = {"uid":(p.uid), "supplierId":(p.supplierId), "orderStatus":"Draft", "type":"Standard",
              "orderPlacedDate":(p.orderDate_iso), "requestedDeliveryDate":(p.requestedDelivery_iso),
              "shipToLocationId":(##class(CrunchCo.Config).Get("warehouse")), "orderValue":(p.value), "orderCurrency":"USD", "dataSource":(..#DATASOURCE)}
    set line = {"uid":(p.uid_"-10"), "purchaseOrderId":(p.uid), "lineNumber":"10", "productId":(item), "quantity":(p.quantity), "unitOfMeasure":"Each",
                "status":"Draft", "value":(p.value), "valueCurrency":"USD", "requestedDeliveryDate":(p.requestedDelivery_iso), "shipToLocationId":(po.shipToLocationId)}
    new %request, %response
    set %request = ##class(%CSP.Request).%New(), %response = ##class(%CSP.Response).%New()
    set r = ..Quiet("SC.Core.API.Data.PurchaseOrderApiImpl", "CreatePurchaseOrder", po)
    if '$isobject(##class(SC.Data.PurchaseOrder).uidIndexOpen(p.uid)) {
        do ##class(CrunchCo.API.Error).Throw("502 Bad Gateway", "SCO_REJECTED_PO", "SCO did not create the purchase order.", {"scoMessage":($select($isobject(r): r.Message, 1: ""))})
    }
    set %response = ##class(%CSP.Response).%New()
    set r = ..Quiet("SC.Core.API.Data.PurchaseOrderLineApiImpl", "CreatePurchaseOrderLine", line)
    if '$isobject(##class(SC.Data.PurchaseOrderLine).uidIndexOpen(line.uid)) {
        // no half orders: remove the header again
        set %response = ##class(%CSP.Response).%New()
        do ..Quiet("SC.Core.API.Data.PurchaseOrderApiImpl", "DeletePurchaseOrder", p.uid)
        do ##class(CrunchCo.API.Error).Throw("502 Bad Gateway", "SCO_REJECTED_PO_LINE", "SCO did not create the purchase order line.", {"scoMessage":($select($isobject(r): r.Message, 1: ""))})
    }
    set out = {"result":"drafted", "purchaseOrder":(..POView(p.uid)), "recheck":(p.recheck), "why":(p), "via":"SC.Core.API.Data.PurchaseOrderApiImpl.CreatePurchaseOrder + PurchaseOrderLineApiImpl.CreatePurchaseOrderLine"}
    quit out
}

/// The re-check DraftPurchaseOrder runs just before it writes: fresh stock, open-order demand and inbound trucks
/// by ETA, projected to the day the purchase order would be requested for.
///   projectedLow  = shippable now + units on trucks due by then that are not past their ETA - units all open store
///                   orders still need (trucks already past their ETA are not counted: they may not come)
///   projectedHigh = projectedLow + units on trucks already past their ETA
/// verdict "covered" when projectedLow is at or above the minimum: the trucks on time already fill the gap.
ClassMethod Recheck(item As %String, p As %DynamicObject) As %DynamicObject
{
    set asOfH = ##class(CrunchCo.Config).AsOfH(), reqH = $zdateh(p.requestedDelivery, 3)
    set owed = 0
    set rs = ##class(%SQL.Statement).%ExecDirect(, "SELECT so.committedShipDate AS due, SUM(sol.quantity * b.quantity) AS need FROM SC_Data.SalesOrderLine sol JOIN SC_Data.SalesOrder so ON so.uid = sol.salesOrderId JOIN SC_Data.BOM b ON b.productId = sol.productId AND (b.isAlternate IS NULL OR b.isAlternate = 0) WHERE b.itemId = ? AND so.orderStatus IN ('Open','PartialShip') GROUP BY so.uid, so.committedShipDate", item)
    while rs.%Next() {
        set owed = owed + rs.need
    }
    set onTime = 0, overdue = 0, after = 0, trucks = 0
    set rs = ##class(%SQL.Statement).%ExecDirect(, "SELECT s.estimatedTimeOfArrival AS eta, l.quantityShipped AS units FROM SC_Data.SupplyShipmentLine l JOIN SC_Data.SupplyShipment s ON s.uid = l.supplyShipmentId WHERE l.productId = ? AND s.actualTimeOfArrival IS NULL", item)
    while rs.%Next() {
        set e = ##class(CrunchCo.BI.Util).DayOf(rs.%Get("eta")), u = +rs.%Get("units"), trucks = trucks + 1
        if e = "" { set after = after + u }
        elseif e < asOfH { set overdue = overdue + u }
        elseif e <= reqH { set onTime = onTime + u }
        else { set after = after + u }
    }
    set low = p.shippable + onTime - owed, high = low + overdue
    set out = {"checkedAt":($zdatetime($ztimestamp, 3, 1)_"Z"), "asOf":($zdate(asOfH, 3)), "until":(p.requestedDelivery),
        "shippable":(p.shippable), "minStock":(p.minStock), "owedToOpenOrders":(owed), "inboundOnTime":(onTime), "inboundPastEta":(overdue), "inboundLater":(after), "trucks":(trucks),
        "projectedLow":(low), "projectedHigh":(high), "verdict":($select(low >= p.minStock: "covered", 1: "short"))}
    set until = ##class(CrunchCo.API.Monday).D(p.requestedDelivery)
    set out.summary = "Re-checked live: "_$fnumber(p.shippable, ",")_" on the shelf + "_$fnumber(onTime, ",")_" on trucks due by "_until_" - "_$fnumber(owed, ",")_
        " owed to open orders = "_$fnumber(low, ",")_" by "_until_
        $select(overdue: " ("_$fnumber(high, ",")_" if the "_$fnumber(overdue, ",")_" on trucks past their ETA come too)", 1: "")_
        $select(out.verdict = "covered": ", not below the minimum of "_$fnumber(p.minStock, ",")_": no PO needed unless those trucks slip.",
                1: ", below the minimum of "_$fnumber(p.minStock, ",")_": still short by "_$fnumber(p.minStock - low, ",")_".")
    quit out
}

/// A purchase order and its lines, as stored in SC_Data.
ClassMethod POView(uid As %String) As %DynamicObject
{
    set po = ##class(SC.Data.PurchaseOrder).uidIndexOpen(uid)
    quit:'$isobject(po) ""
    set out = {"uid":(po.uid), "status":(po.orderStatus), "supplierId":(po.supplierId), "supplier":(##class(CrunchCo.BI.Util).SupplierName(po.supplierId)), "orderPlacedDate":($extract(po.orderPlacedDate, 1, 10)), "requestedDeliveryDate":($extract(po.requestedDeliveryDate, 1, 10)), "value":(+po.orderValue), "dataSource":(po.dataSource), "lines":[]}
    set rs = ##class(%SQL.Statement).%ExecDirect(, "SELECT uid, productId, quantity, status FROM SC_Data.PurchaseOrderLine WHERE purchaseOrderId = ? ORDER BY lineNumber", uid)
    while rs.%Next() { do out.lines.%Push({"uid":(rs.uid), "item":(rs.productId), "quantity":(+rs.quantity), "status":(rs.status)}) }
    quit out
}

/// Draft purchase orders created from the dashboard, by item.
ClassMethod Drafts() As %DynamicObject
{
    set out = {}, prefix = ..#DRAFTPREFIX
    set rs = ##class(%SQL.Statement).%ExecDirect(, "SELECT po.uid, l.productId, l.quantity, po.supplierId, po.requestedDeliveryDate FROM SC_Data.PurchaseOrder po JOIN SC_Data.PurchaseOrderLine l ON l.purchaseOrderId = po.uid WHERE po.uid %STARTSWITH ? AND po.orderStatus = 'Draft'", prefix)
    while rs.%Next() { do out.%Set(rs.productId, {"uid":(rs.uid), "quantity":(+rs.quantity), "supplier":(##class(CrunchCo.BI.Util).SupplierName(rs.supplierId)), "requestedDelivery":($extract(rs.requestedDeliveryDate, 1, 10))}) }
    quit out
}

/// The last n entries of the audit trail, newest first.
ClassMethod Log(n As %Integer = 20) As %DynamicArray
{
    set out = []
    set n = $select(n?1.3N: n, 1: 20)
    set rs = ##class(%SQL.Statement).%ExecDirect(, "SELECT TOP "_n_" loggedAt, userName, action, target, outcome, httpStatus, detail FROM CrunchCo_Data.ActionLog ORDER BY ID DESC")
    while rs.%Next() { do out.%Push({"at":(rs.loggedAt_"Z"), "user":(rs.userName), "action":(rs.action), "target":(rs.target), "outcome":(rs.outcome), "httpStatus":(+rs.httpStatus), "detail":(rs.detail)}) }
    quit out
}

ClassMethod SupplierId(name As %String) As %String
{
    &sql(SELECT uid INTO :id FROM SC_Data.Supplier WHERE name = :name)
    quit $select(SQLCODE = 0: id, 1: "")
}

/// A required string field of the JSON body, trimmed, with a length check.
ClassMethod Field(body As %DynamicObject, name As %String, min As %Integer, max As %Integer, code As %String, msg As %String) As %String
{
    set v = ""
    if $isobject(body) && (body.%GetTypeOf(name) = "string") set v = $zstrip(body.%Get(name), "<>W")
    if ($length(v) < min) || ($length(v) > max) do ##class(CrunchCo.API.Error).Throw("400 Bad Request", code, msg)
    quit v
}

/// Calls an SCO API implementation with its debug output (SCO 1.7.3 writes "sql: ..." lines to the
/// current device) sent to the null device, so it cannot end up in our JSON response.
ClassMethod Quiet(cls As %String, method As %String, args...) As %DynamicAbstractObject
{
    set io = $io, null = ##class(%Device).GetNullDevice(), r = ""
    open null use null
    try {
        set r = $classmethod(cls, method, args...)
    } catch ex {
        set r = {"Status":"Error", "Message":($extract(ex.DisplayString(), 1, 200))}
    }
    use io close null
    quit r
}

/// SC.Core.API.KPI.IssueApiImpl.CloseIssue, quietly, with its status code.
ClassMethod QuietClose(uid As %String, body As %DynamicObject, Output code As %Integer) As %DynamicAbstractObject
{
    set io = $io, null = ##class(%Device).GetNullDevice(), r = "", code = ""
    open null use null
    try {
        set r = ##class(SC.Core.API.KPI.IssueApiImpl).CloseIssue(uid, body, .code)
    } catch ex {
        set r = {"Status":"Error", "Message":($extract(ex.DisplayString(), 1, 200))}
    }
    use io close null
    quit r
}

}
