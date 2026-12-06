/// First-expired-first-out lot selection for the packing line.
Class CrunchCo.API.Lots
{

/// The in-stock lot of item that expires next, skipping expired lots and lots that expire
/// within minDays of asOf (they can no longer be shipped to stores).
/// A lot is eligible when quantity > 0 and expirationDate (date part) >= asOf + minDays.
/// Throws CrunchCo.API.Error: 400 BAD_ITEM / BAD_DATE / BAD_MIN_DAYS, 404 ITEM_NOT_FOUND / NO_STOCK / NO_SHIPPABLE_LOT.
ClassMethod NextLot(item As %String, asOf As %String = "", minDays As %String = "") As %DynamicObject
{
    set ctx = ..Context(item, asOf, minDays)
    set lots = ..Classify(ctx)
    set eligible = lots.eligible
    if eligible.%Size() = 0 {
        if lots.total = 0 {
            set msg = "No stock of "_ctx.itemId_" ("_ctx.itemName_") in the warehouse."
            if ctx.itemType = "Product" set msg = msg_" It is a finished gift basket that is packed to order; ask for one of its components instead."
            do ##class(CrunchCo.API.Error).Throw("404 Not Found", "NO_STOCK", msg, {"item":(ctx.itemId), "components":(..Components(ctx.itemId))})
        }
        do ##class(CrunchCo.API.Error).Throw("404 Not Found", "NO_SHIPPABLE_LOT",
            "Every in-stock lot of "_ctx.itemId_" ("_ctx.itemName_") is expired or expires before "_ctx.shipCutoff_", so none can ship to stores.",
            {"item":(ctx.itemId), "asOf":(ctx.asOf), "shipCutoff":(ctx.shipCutoff), "skipped":(lots.skipped)})
    }
    set result = {
        "item":{"id":(ctx.itemId), "name":(ctx.itemName)},
        "asOf":(ctx.asOf), "minShelfLifeDays":(ctx.minDays), "shipCutoff":(ctx.shipCutoff),
        "lot":(eligible.%Get(0)),
        "skipped":(lots.skipped),
        "nextLots":[]
    }
    for i=1:1:2 { if eligible.%Size() > i do result.nextLots.%Push(eligible.%Get(i)) }
    quit result
}

/// Every lot of an item with its status, for the dashboard.
ClassMethod AllLots(item As %String, asOf As %String = "", minDays As %String = "") As %DynamicObject
{
    set ctx = ..Context(item, asOf, minDays)
    set lots = ..Classify(ctx)
    quit {"item":{"id":(ctx.itemId), "name":(ctx.itemName)}, "asOf":(ctx.asOf), "shipCutoff":(ctx.shipCutoff), "lots":(lots.all), "skipped":(lots.skipped)}
}

/// Validates the inputs; returns {itemId,itemName,itemType,asOf,asOfH,minDays,shipCutoff,cutoffH}.
ClassMethod Context(item As %String, asOf As %String, minDays As %String) As %DynamicObject [ Private ]
{
    set item = $zstrip($get(item), "<>W")
    if item = "" do ##class(CrunchCo.API.Error).Throw("400 Bad Request", "BAD_ITEM", "Give the item id, for example /crunchco/api/lots/next/PART003 or ?item=PART003.")
    if '$match(item, "[A-Za-z0-9][A-Za-z0-9_.\-]{0,63}") do ##class(CrunchCo.API.Error).Throw("400 Bad Request", "BAD_ITEM", "Item ids are 1-64 letters, digits, '.', '_' or '-'.")
    set up = $zconvert(item, "U")
    &sql(SELECT uid, name, type INTO :id, :name, :type FROM SC_Data.Product WHERE %SQLUPPER(uid) = %SQLUPPER(:up))
    if SQLCODE = 100 do ##class(CrunchCo.API.Error).Throw("404 Not Found", "ITEM_NOT_FOUND", "Unknown item '"_item_"'. Item ids look like PART003 (parts) or PROD001 (gift baskets).")
    if SQLCODE '= 0 do ##class(CrunchCo.API.Error).Throw("500 Internal Server Error", "DB_ERROR", "Product lookup failed (SQLCODE "_SQLCODE_").")
    if asOf = "" {
        set asOfH = ##class(CrunchCo.Config).AsOfH()
    } else {
        if '$match(asOf, "\d{4}-\d{2}-\d{2}") do ##class(CrunchCo.API.Error).Throw("400 Bad Request", "BAD_DATE", "asOf must be a date like 2026-12-11.")
        set asOfH = $zdateh(asOf, 3, , , , , , , "")
        if asOfH = "" do ##class(CrunchCo.API.Error).Throw("400 Bad Request", "BAD_DATE", "asOf '"_asOf_"' is not a valid date.")
    }
    if minDays = "" {
        set minDays = +##class(CrunchCo.Config).Get("minShelfDays")
    } else {
        if '$match(minDays, "\d{1,3}") || (minDays > 365) do ##class(CrunchCo.API.Error).Throw("400 Bad Request", "BAD_MIN_DAYS", "minDays must be a whole number of days from 0 to 365.")
        set minDays = +minDays
    }
    quit {"itemId":(id), "itemName":(name), "itemType":(type), "asOf":($zdate(asOfH, 3)), "asOfH":(asOfH), "minDays":(minDays), "shipCutoff":($zdate(asOfH + minDays, 3)), "cutoffH":(asOfH + minDays)}
}

/// Splits the item's warehouse lots into eligible (sorted by expiry), expired and too-soon.
ClassMethod Classify(ctx As %DynamicObject) As %DynamicObject [ Private ]
{
    set eligible = [], all = [], total = 0
    set skipped = {"expired":{"lots":0, "quantity":0}, "tooSoon":{"lots":0, "quantity":0}}
    set wh = ##class(CrunchCo.Config).Get("warehouse")
    set rs = ##class(%SQL.Statement).%ExecDirect(, "SELECT uid, lotNumber, quantity, quantityUom, expirationDate, siteLocationId FROM SC_Data.ProductInventory WHERE productId = ? AND siteLocationId = ? AND quantity > 0 ORDER BY CASE WHEN expirationDate IS NULL THEN 1 ELSE 0 END, expirationDate, uid", ctx.itemId, wh)
    while rs.%Next() {
        set total = total + 1
        set exp = rs.expirationDate, expH = ##class(CrunchCo.BI.Util).DayOf(exp)
        set lot = {"lotId":(rs.uid), "lotNumber":(rs.lotNumber), "quantity":(+rs.quantity), "uom":(rs.quantityUom), "expirationDate":($extract(exp, 1, 10)), "daysToExpiry":($select(expH = "": "", 1: expH - ctx.asOfH)), "locationId":(rs.siteLocationId)}
        if rs.lotNumber = "" do lot.%Set("lotNumber", "", "null")
        if expH = "" {
            set lot.status = "eligible", lot.daysToExpiry = "" do lot.%Set("daysToExpiry", "", "null")
        } elseif expH < ctx.asOfH {
            set lot.status = "expired", skipped.expired.lots = skipped.expired.lots + 1, skipped.expired.quantity = skipped.expired.quantity + rs.quantity
        } elseif expH < ctx.cutoffH {
            set lot.status = "tooSoon", skipped.tooSoon.lots = skipped.tooSoon.lots + 1, skipped.tooSoon.quantity = skipped.tooSoon.quantity + rs.quantity
        } else {
            set lot.status = "eligible"
        }
        do all.%Push(lot)
        if lot.status = "eligible" do eligible.%Push(lot)
    }
    quit {"eligible":(eligible), "all":(all), "skipped":(skipped), "total":(total)}
}

/// BOM components of a finished product: [{itemId,name,quantity}]
ClassMethod Components(productId As %String) As %DynamicArray
{
    set out = []
    set rs = ##class(%SQL.Statement).%ExecDirect(, "SELECT b.itemId, p.name, b.quantity FROM SC_Data.BOM b LEFT JOIN SC_Data.Product p ON p.uid = b.itemId WHERE b.productId = ? AND (b.isAlternate = 0 OR b.isAlternate IS NULL) ORDER BY b.itemId", productId)
    while rs.%Next() { do out.%Push({"itemId":(rs.itemId), "name":(rs.name), "quantity":(+rs.quantity)}) }
    quit out
}

}
