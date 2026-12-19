/// Write-back from "Do this first" (CrunchCo.API.Actions) on fixtures of its own: an SCO issue ZTEST-WB-1
/// and a part ZTEST-WB-PART that is below its minimum stock, bought before from two suppliers.
/// Everything the tests create is removed afterwards.
Class CrunchCo.Tests.WriteBack Extends %UnitTest.TestCase
{

Parameter ISSUE = "ZTEST-WB-1";

/// Stays open: the validation test checks that refused requests change nothing.
Parameter ISSUE2 = "ZTEST-WB-2";

Parameter PART = "ZTEST-WB-PART";

Method OnBeforeAllTests() As %Status
{
    do ..Cleanup()
    set wh = ##class(CrunchCo.Config).Get("warehouse"), part = ..#PART
    set i = ##class(SC.Data.Issue).%New()
    set i.uid = ..#ISSUE, i.status = "open", i.issueCategory = "ZTEST", i.triggerType = "API", i.description = "Write-back test issue", i.severity = 1
    set sc = i.%Save()
    quit:$$$ISERR(sc) sc
    set i = ##class(SC.Data.Issue).%New()
    set i.uid = ..#ISSUE2, i.status = "open", i.issueCategory = "ZTEST", i.triggerType = "API", i.description = "Write-back test issue 2", i.severity = 1
    set sc = i.%Save()
    quit:$$$ISERR(sc) sc
    &sql(INSERT INTO SC_Data.Product (uid, name, type) VALUES (:part, 'Test candy', 'Part'))
    &sql(INSERT INTO SC_Data.ProductInventory (uid, productId, siteLocationId, lotNumber, quantity, quantityUom, expirationDate)
         VALUES ('ZTEST-WB-LOT', :part, :wh, 'WB1', 5, 'Each', '2027-06-01 00:00:00'))
    &sql(INSERT INTO SC_Data.InventoryThreshold (uid, productId, siteLocationId, quantityLowerThreshold) VALUES ('ZTEST-WB-THR', :part, :wh, 100))
    // bought before from Cocoa Ridge (SUP-0003, keeps 67.0% of promises) and North Pole (SUP-0001, 55.6%)
    for k = 1, 3 {
        set po = "ZTEST-WB-PO"_k, sup = "SUP-000"_k, line = po_"-10"
        &sql(INSERT INTO SC_Data.PurchaseOrder (uid, supplierId, orderStatus, orderPlacedDate, requestedDeliveryDate, shipToLocationId) VALUES (:po, :sup, 'Closed', '2026-11-01 00:00:00', '2026-11-09 00:00:00', :wh))
        &sql(INSERT INTO SC_Data.PurchaseOrderLine (uid, purchaseOrderId, lineNumber, productId, quantity, value) VALUES (:line, :po, '10', :part, 100, 250))
    }
    quit $select(SQLCODE: $$$ERROR($$$GeneralError, "fixture insert failed, SQLCODE "_SQLCODE), 1: $$$OK)
}

Method OnAfterAllTests() As %Status
{
    do ..Cleanup()
    quit $$$OK
}

ClassMethod Cleanup()
{
    set part = ..#PART, issue = ..#ISSUE, draft = ##class(CrunchCo.API.Actions).#DRAFTPREFIX_..#PART_"-"
    set issue2 = ..#ISSUE2
    &sql(DELETE FROM SC_Data.Issue WHERE uid IN (:issue, :issue2))
    &sql(DELETE FROM SC_Data.PurchaseOrderLine WHERE productId = :part)
    &sql(DELETE FROM SC_Data.PurchaseOrder WHERE uid %STARTSWITH 'ZTEST-WB-' OR uid %STARTSWITH :draft)
    &sql(DELETE FROM SC_Data.InventoryThreshold WHERE uid = 'ZTEST-WB-THR')
    &sql(DELETE FROM SC_Data.ProductInventory WHERE uid = 'ZTEST-WB-LOT')
    &sql(DELETE FROM SC_Data.Product WHERE uid = :part)
    kill ^||CrunchCo.UnitCost(part)
}

/// Runs an Actions method; returns the API error code, or "" when it succeeded (result in r).
Method Call(method As %String, body As %DynamicObject, Output r) As %String
{
    set r = ""
    try { set r = $classmethod("CrunchCo.API.Actions", method, body) } catch e {
        throw:'e.%IsA("CrunchCo.API.Error") e
        quit
    }
    quit $select($isobject($get(e)): e.ErrorCode, 1: "")
}

Method TestCloseIssueValidation()
{
    do $$$AssertEquals(..Call("CloseIssue", {"issueId":"bad id!", "note":"x"}), "BAD_ISSUE_ID", "spaces and ! are refused")
    do $$$AssertEquals(..Call("CloseIssue", {"issueId":123, "note":"x"}), "BAD_ISSUE_ID", "a number is not an id")
    do $$$AssertEquals(..Call("CloseIssue", {"issueId":(..#ISSUE2)}), "BAD_NOTE", "note is required")
    do $$$AssertEquals(..Call("CloseIssue", {"issueId":(..#ISSUE2), "note":"   "}), "BAD_NOTE", "blank note")
    do $$$AssertEquals(..Call("CloseIssue", {"issueId":(..#ISSUE2), "note":($translate($justify("", 401), " ", "n"))}), "BAD_NOTE", "401 characters is too long")
    do $$$AssertEquals(..Call("CloseIssue", {"issueId":(..#ISSUE2), "note":("a"_$char(7)_"b")}), "BAD_NOTE", "control characters refused")
    do $$$AssertEquals(..Call("CloseIssue", {"issueId":"ZTEST-WB-NONE", "note":"x"}), "ISSUE_NOT_FOUND", "unknown issue")
    set issue = ##class(SC.Data.Issue).uidIndexOpen(..#ISSUE2)
    do $$$AssertEquals(issue.status, "open", "refused requests changed nothing")
}

/// Closes through SCO's CloseIssue, with the longest note we allow (SCO keeps 512; above that it says
/// "Successfully closed" and leaves the issue open), and a repeat is answered without a second change.
Method TestCloseIssue()
{
    set note = "Checked the dock "_$translate($justify("", 383), " ", "x")
    do $$$AssertEquals($length(note), 400, "note at the 400-character limit")
    do $$$AssertEquals(..Call("CloseIssue", {"issueId":(..#ISSUE), "note":(note)}, .r), "", "closed without error")
    do $$$AssertEquals(r.result, "closed", "result closed")
    set issue = ##class(SC.Data.Issue).uidIndexOpen(..#ISSUE)
    do $$$AssertEquals(issue.status, "closed", "SCO issue is closed")
    do $$$AssertEquals(issue.resolutionType, "manual", "resolution type set by SCO's CloseIssue")
    do $$$AssertTrue(issue.resolutionNote [ "Checked the dock", "note saved")
    do $$$AssertTrue(issue.resolutionNote [ ("closed by "_$username), "user name saved in the note")
    do $$$AssertEquals(..Call("CloseIssue", {"issueId":(..#ISSUE), "note":"again"}, .r), "", "repeat is not an error")
    do $$$AssertEquals(r.result, "alreadyClosed", "repeat answers alreadyClosed")
    kill issue
    set issue = ##class(SC.Data.Issue).uidIndexOpen(..#ISSUE)
    do $$$AssertTrue(issue.resolutionNote '[ "again", "repeat did not change the note")
}

Method TestDraftProposal()
{
    set p = ##class(CrunchCo.API.Actions).DraftProposal(..#PART)
    do $$$AssertTrue($isobject(p), "a part 95 units below its minimum gets a proposal")
    quit:'$isobject(p)
    do $$$AssertEquals(p.gapToMinimum, 95, "gap = 100 - 5")
    do $$$AssertEquals(p.quantity, 100, "rounded up to 10")
    do $$$AssertEquals(p.supplierId, "SUP-0003", "the supplier that keeps its promises best among those it was bought from (Cocoa Ridge)")
    // control: without the Cocoa Ridge history the other supplier is chosen, so the history is what decides
    set part = ..#PART
    &sql(DELETE FROM SC_Data.PurchaseOrderLine WHERE uid = 'ZTEST-WB-PO3-10')
    set p2 = ##class(CrunchCo.API.Actions).DraftProposal(..#PART)
    do $$$AssertEquals(p2.supplierId, "SUP-0001", "control: only North Pole history -> North Pole")
    &sql(INSERT INTO SC_Data.PurchaseOrderLine (uid, purchaseOrderId, lineNumber, productId, quantity, value) VALUES ('ZTEST-WB-PO3-10', 'ZTEST-WB-PO3', '10', :part, 100, 250))
    do $$$AssertEquals(##class(CrunchCo.API.Actions).DraftProposal("PART003"), "", "an item above its minimum gets no proposal")
}

Method TestDraftPurchaseOrder()
{
    do $$$AssertEquals(..Call("DraftPurchaseOrder", {"item":"bad id!"}), "BAD_ITEM", "bad item id")
    do $$$AssertEquals(..Call("DraftPurchaseOrder", {"item":"ZTEST-NOPE"}), "ITEM_NOT_FOUND", "unknown item")
    do $$$AssertEquals(..Call("DraftPurchaseOrder", {"item":"PROD001"}), "NOT_A_PART", "gift baskets are not ordered")
    do $$$AssertEquals(..Call("DraftPurchaseOrder", {"item":"PART003"}), "NOT_SHORT", "an item above its minimum")
    do $$$AssertEquals(..Call("DraftPurchaseOrder", {"item":($zconvert(..#PART, "L"))}, .r), "", "drafted (lower-case id accepted)")
    do $$$AssertEquals(r.result, "drafted", "result drafted")
    set uid = ##class(CrunchCo.API.Actions).#DRAFTPREFIX_..#PART_"-"_$translate(##class(CrunchCo.Config).AsOf(), "-")
    set po = ##class(SC.Data.PurchaseOrder).uidIndexOpen(uid)
    do $$$AssertTrue($isobject(po), "purchase order "_uid_" is in SC_Data")
    quit:'$isobject(po)
    do $$$AssertEquals(po.orderStatus, "Draft", "status Draft")
    do $$$AssertEquals(po.supplierId, "SUP-0003", "supplier")
    do $$$AssertEquals(po.dataSource, "CrunchCo Warehouse Monday", "dataSource marks where it came from")
    &sql(SELECT COUNT(*), SUM(quantity) INTO :n, :q FROM SC_Data.PurchaseOrderLine WHERE purchaseOrderId = :uid)
    do $$$AssertEquals(n, 1, "one line")
    do $$$AssertEquals(q, 100, "line quantity 100")
    do $$$AssertEquals(..Call("DraftPurchaseOrder", {"item":(..#PART)}, .r), "", "repeat is not an error")
    do $$$AssertEquals(r.result, "alreadyDrafted", "repeat answers alreadyDrafted")
    &sql(SELECT COUNT(*) INTO :n FROM SC_Data.PurchaseOrder WHERE uid %STARTSWITH :uid)
    do $$$AssertEquals(n, 1, "still one purchase order")
    do $$$AssertTrue($isobject(##class(CrunchCo.API.Actions).Drafts().%Get(..#PART)), "the dashboard sees the draft")
}

}
