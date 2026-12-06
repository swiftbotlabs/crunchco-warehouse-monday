/// Next-expiring lot API (CrunchCo.API.Lots) against a fixed fixture item, independent of the dataset.
/// Fixture: item ZTEST-LOTS at the warehouse, asOf 2026-12-11, minDays 21, so the ship cutoff is 2027-01-01.
Class CrunchCo.Tests.Lots Extends %UnitTest.TestCase
{

Parameter ITEM = "ZTEST-LOTS";

Parameter EMPTY = "ZTEST-EMPTY";

Parameter ASOF = "2026-12-11";

Method OnBeforeAllTests() As %Status
{
    do ..Cleanup()
    set wh = ##class(CrunchCo.Config).Get("warehouse"), item = ..#ITEM, empty = ..#EMPTY
    &sql(INSERT INTO SC_Data.Product (uid, name, type) VALUES (:item, 'Test cookies', 'Part'))
    &sql(INSERT INTO SC_Data.Product (uid, name, type) VALUES (:empty, 'Test basket', 'Product'))
    // lotNumber, quantity, expiration, location
    for row = $lb("EXPIRED", 5, "2026-12-01 10:00:00", wh),
              $lb("TOOSOON", 7, "2026-12-20 10:00:00", wh),
              $lb("LATER", 9, "2027-02-15 10:00:00", wh),
              $lb("NEXT", 3, "2027-01-05 10:00:00", wh),
              $lb("BOUNDARY", 2, "2027-01-01 08:00:00", wh),
              $lb("EMPTYLOT", 0, "2027-01-02 10:00:00", wh),
              $lb("ELSEWHERE", 50, "2027-01-01 09:00:00", "LOC-CUST-1") {
        set uid = "ZTEST-"_$li(row, 1), lot = $li(row, 1), qty = $li(row, 2), exp = $li(row, 3), loc = $li(row, 4)
        &sql(INSERT INTO SC_Data.ProductInventory (uid, productId, siteLocationId, lotNumber, quantity, quantityUom, expirationDate)
             VALUES (:uid, :item, :loc, :lot, :qty, 'Each', :exp))
        if SQLCODE quit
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
    &sql(DELETE FROM SC_Data.ProductInventory WHERE uid %STARTSWITH 'ZTEST-')
    set item = ..#ITEM, empty = ..#EMPTY
    &sql(DELETE FROM SC_Data.Product WHERE uid IN (:item, :empty))
}

/// Runs NextLot and returns the API error code, or "" when it succeeded (result in r).
Method Call(item, asOf = "", minDays = "", Output r) As %String
{
    set r = ""
    try { set r = ##class(CrunchCo.API.Lots).NextLot(item, asOf, minDays) quit } catch e {
        throw:'e.%IsA("CrunchCo.API.Error") e
        set r = e
    }
    quit $select($isobject(r) && r.%IsA("CrunchCo.API.Error"): r.ErrorCode, 1: "")
}

/// Expiry exactly on the cutoff day ships; expired, too-soon, empty and other-site lots are skipped.
Method TestPicksNextShippableLot()
{
    set code = ..Call(..#ITEM, ..#ASOF, 21, .r)
    do $$$AssertEquals(code, "", "no error")
    quit:code'=""
    do $$$AssertEquals(r.lot.lotNumber, "BOUNDARY", "lot expiring on the cutoff day (2027-01-01) is picked first")
    do $$$AssertEquals(r.shipCutoff, "2027-01-01", "cutoff = asOf + 21 days")
    do $$$AssertEquals(r.lot.daysToExpiry, 21, "days to expiry")
    do $$$AssertEquals(r.nextLots.%Get(0).lotNumber, "NEXT", "second choice")
    do $$$AssertEquals(r.nextLots.%Get(1).lotNumber, "LATER", "third choice")
    do $$$AssertEquals(r.skipped.expired.lots, 1, "one expired lot skipped")
    do $$$AssertEquals(r.skipped.expired.quantity, 5, "expired quantity")
    do $$$AssertEquals(r.skipped.tooSoon.lots, 1, "one too-soon lot skipped")
    do $$$AssertEquals(r.skipped.tooSoon.quantity, 7, "too-soon quantity")
}

/// Positive control for the 3-week rule: with minDays=0 the too-soon lot is the answer,
/// so it is the rule (not the data) that keeps it out above.
Method TestShelfLifeRuleIsWhatSkipsTooSoon()
{
    set code = ..Call(..#ITEM, ..#ASOF, 0, .r)
    do $$$AssertEquals(code, "", "no error")
    quit:code'=""
    do $$$AssertEquals(r.lot.lotNumber, "TOOSOON", "minDays=0 picks the lot expiring 2026-12-20")
    do $$$AssertEquals(r.skipped.expired.lots, 1, "expired lots are still skipped")
}

Method TestCaseInsensitiveItem()
{
    set code = ..Call($zconvert(..#ITEM, "L"), ..#ASOF, 21, .r)
    do $$$AssertEquals(code, "", "lower-case id accepted")
    do:code="" $$$AssertEquals(r.item.id, ..#ITEM, "canonical id returned")
}

Method TestNoShippableLot()
{
    do $$$AssertEquals(..Call(..#ITEM, "2027-06-01", 21, .r), "NO_SHIPPABLE_LOT", "everything expired by mid 2027")
    do $$$AssertEquals(r.HttpStatus, "404 Not Found", "404")
}

Method TestNoStockSuggestsComponents()
{
    do $$$AssertEquals(..Call(..#EMPTY, ..#ASOF, 21, .r), "NO_STOCK", "finished basket without stock")
    do $$$AssertTrue(r.Details.%IsDefined("components"), "components listed")
}

Method TestBadInput()
{
    do $$$AssertEquals(..Call("NO-SUCH-ITEM"), "ITEM_NOT_FOUND", "unknown item -> 404")
    do $$$AssertEquals(..Call(""), "BAD_ITEM", "empty item -> 400")
    do $$$AssertEquals(..Call("x'; DROP TABLE"), "BAD_ITEM", "injection-looking id -> 400")
    do $$$AssertEquals(..Call($translate($justify("", 65), " ", "A")), "BAD_ITEM", "65-char id -> 400")
    do $$$AssertEquals(..Call(..#ITEM, "2027-02-30"), "BAD_DATE", "impossible date -> 400")
    do $$$AssertEquals(..Call(..#ITEM, "11/12/2026"), "BAD_DATE", "wrong date format -> 400")
    do $$$AssertEquals(..Call(..#ITEM, ..#ASOF, 366), "BAD_MIN_DAYS", "minDays above 365 -> 400")
    do $$$AssertEquals(..Call(..#ITEM, ..#ASOF, "-1"), "BAD_MIN_DAYS", "negative minDays -> 400")
}

/// The real dataset: PART003 (Butter Sugar Cookies) on 2026-12-11 skips its too-soon lots.
Method TestDatasetPART003()
{
    set code = ..Call("PART003", "2026-12-11", 21, .r)
    do $$$AssertEquals(code, "", "no error")
    quit:code'=""
    do $$$AssertTrue(r.lot.expirationDate ] "2026-12-31", "picked lot expires on/after 2027-01-01: "_r.lot.expirationDate)
    do $$$AssertTrue(r.skipped.tooSoon.lots > 0, "dataset has too-soon lots for PART003: "_r.skipped.tooSoon.lots)
}

}
