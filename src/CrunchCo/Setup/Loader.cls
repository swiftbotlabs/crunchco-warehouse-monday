/// Loads the CrunchCo contest dataset (CSV files) into the standard SCO data model (SC_Data.*).
///
/// The contest CSV headers do not use the SC_Data column names (PlacedDate vs orderPlacedDate,
/// ShipTo vs shipToLocationId, ETA vs estimatedTimeOfArrival, DeliveryDate vs actualTimeOfArrival...),
/// so a loader that matches headers to columns by name silently drops those columns. This loader
/// uses an explicit, reviewed map per file (XData FileMap) and reports every header it did not use.
///
/// Written in Embedded Python: csv parsing + parameterised INSERT OR UPDATE through iris.sql,
/// so loading is idempotent (re-running updates rows in place, keyed on uid).
Class CrunchCo.Setup.Loader
{

/// Largest CSV we accept (bytes). The contest files are < 1 MB each.
Parameter MAXFILEBYTES = 20000000;

/// file -> table and header -> column map, in load order (parents before children).
XData FileMap [ MimeType = application/json ]
{
[
 {"file":"locations.csv","table":"Location","map":{"ID":"uid","Name":"name","Type":"type","Status":"status","Street":"street","City":"city","State":"stateProvince","Country":"country","Zip":"postalCode","Coordinates":"coordinates"},"derive":["latlon"]},
 {"file":"carriers.csv","table":"Carrier","map":{"ID":"uid","Name":"name","Type":"type","Status":"status"}},
 {"file":"products.csv","table":"Product","map":{"ID":"uid","Name":"name","Type":"type","Brand":"productBrand","Category":"productCategory","Family":"productFamily"},"ignore":["ImageUrl"]},
 {"file":"suppliers.csv","table":"Supplier","map":{"ID":"uid","Name":"name","Type":"type","Status":"status","PrimaryLocation":"primaryLocationId"}},
 {"file":"customers.csv","table":"Customer","map":{"ID":"uid","Name":"name","Type":"type","Status":"status","PrimaryLocation":"primaryLocationId"}},
 {"file":"BOM.csv","table":"BOM","map":{"bomid":"uid","ProductId":"productId","ItemId":"itemId","Parent Item Id":"parentItemId","Quantity":"quantity","Unit of Measure":"unitOfMeasure","Is Alternate":"isAlternate","SubstituteFor":"substituteFor"},"bool":["isAlternate"]},
 {"file":"inventoryThresholds.csv","table":"InventoryThreshold","map":{"id":"uid","LocationId":"siteLocationId","ProductId":"productId","UpperThreshold":"quantityUpperThreshold","LowerThreshold":"quantityLowerThreshold"}},
 {"file":"demandPlan.csv","table":"DemandPlan","map":{"ID":"uid","Product":"productId","Location":"locationId","StartDate":"startDate","PeriodLength":"timeFrameDays","Quantity":"quantity","QuantityUOM":"quantityUom"}},
 {"file":"productInventory.csv","table":"ProductInventory","map":{"id":"uid","LocationId":"siteLocationId","ProductId":"productId","Quantity":"quantity","UoM":"quantityUom","ExpirationDate":"expirationDate"}},
 {"file":"purchaseOrders.csv","table":"PurchaseOrder","map":{"ID":"uid","SupplierId":"supplierId","Status":"orderStatus","PlacedDate":"orderPlacedDate","ShipTo":"shipToLocationId","OrderValue":"orderValue","ValueCurrency":"orderCurrency","RequestShipDate":"requestedShipDate","RequestedDeliveryDate":"requestedDeliveryDate"}},
 {"file":"purchaseOrderLines.csv","table":"PurchaseOrderLine","map":{"ID":"uid","OrderId":"purchaseOrderId","lineNumber":"lineNumber","ProductId":"productId","Quantity":"quantity","UoM":"unitOfMeasure","Status":"status","Value":"value","Currency":"valueCurrency"}},
 {"file":"supplyShipments.csv","table":"SupplyShipment","map":{"ID":"uid","SupplierId":"supplierId","Status":"status","CarrierID":"carrierId","OriginId":"originLocationId","DestinationId":"destinationLocationId","ShipDate":"actualShipDate","ETA":"estimatedTimeOfArrival","DeliveryDate":"actualTimeOfArrival","RequestedDeliveryDate":"requestedTimeOfArrival","CommittedDeliveryDate":"committedTimeOfArrival","TransportMode":"transportMode","LatestCoordinate":"latestCoordinate"},"copy":{"actualTimeOfArrival":"deliveredDateTime"}},
 {"file":"supplyShipmentLines.csv","table":"SupplyShipmentLine","map":{"ID":"uid","ShipmentId":"supplyShipmentId","lineNumber":"lineNumber","OrderLineId":"purchaseOrderLineId","OrderId":"purchaseOrderId","OrderLineNumber":"purchaseOrderLineNumber","ProductId":"productId","Quantity":"quantityShipped","UoM":"unitOfMeasure"}},
 {"file":"salesOrders.csv","table":"SalesOrder","map":{"ID":"uid","CustomerId":"customerId","Status":"orderStatus","PlacedDate":"orderPlacedDate","ShipTo":"shipToLocationId","OrderValue":"orderValue","ValueCurrency":"orderCurrency","RequestShipDate":"requestedShipDate","RequestedDeliveryDate":"requestedDeliveryDate","CommittedShipDate":"committedShipDate","CommittedDeliveryDate":"committedDeliveryDate"},"ignore":["Type"]},
 {"file":"salesOrderLines.csv","table":"SalesOrderLine","map":{"ID":"uid","OrderId":"salesOrderId","lineNumber":"lineNumber","ProductId":"productId","Quantity":"quantity","UoM":"unitOfMeasure","Status":"status","Value":"value","Currency":"valueCurrency"}},
 {"file":"salesShipments.csv","table":"SalesShipment","map":{"ID":"uid","CustomerId":"customerId","Status":"status","CarrierID":"carrierId","OriginId":"originLocationId","DestinationId":"destinationLocationId","ShipDate":"actualShipDate","ETA":"estimatedTimeOfArrival","DeliveryDate":"actualTimeOfArrival","RequestedDeliveryDate":"requestedTimeOfArrival","CommittedDeliveryDate":"committedTimeOfArrival","TransportMode":"transportMode","LatestCoordinate":"latestCoordinate"},"copy":{"actualTimeOfArrival":"deliveredDateTime"}},
 {"file":"salesShipmentLines.csv","table":"SalesShipmentLine","map":{"ID":"uid","ShipmentId":"salesShipmentId","lineNumber":"lineNumber","OrderLineId":"salesOrderLineId","OrderId":"salesOrderId","OrderLineNumber":"salesOrderLineNumber","ProductId":"productId","Quantity":"quantityShipped","UoM":"unitOfMeasure"}}
]
}

/// Load every file of the map from directory dir. Returns a JSON summary string.
/// Downloads the contest dataset from the organisers' setup repository (sc-developer-contest-setup, pinned commit) into dir,
/// as the organisers asked ("have the script fetch the dataset from the artifacts"), so the CSVs are not kept in this repository.
/// Every file is checked against dir/SHA256SUMS; a file that is already there with the right checksum is not downloaded again.
/// Returns JSON {"ok":..., "fetched":[...], "present":[...], "errors":[...]}.
///   write ##class(CrunchCo.Setup.Loader).FetchDataset("/home/irisowner/crunchco/data/dataset")
ClassMethod FetchDataset(dir As %String) As %String [ Language = python ]
{
import hashlib, json, os, urllib.request

BASE = "https://raw.githubusercontent.com/isc-chlangle/sc-developer-contest-setup/90f15b90705043aab2cd79092db925acc3604a62/dataset/"
out = {"ok": True, "fetched": [], "present": [], "errors": [], "source": BASE}
root = os.path.realpath(dir)
try:
    sums = [l.split() for l in open(os.path.join(root, "SHA256SUMS")) if l.strip()]
except OSError as e:
    out["ok"] = False; out["errors"].append("no SHA256SUMS in " + root + ": " + str(e)); return json.dumps(out)

def sha(path):
    h = hashlib.sha256()
    with open(path, "rb") as fh:
        for chunk in iter(lambda: fh.read(65536), b""):
            h.update(chunk)
    return h.hexdigest()

for want, name in sums:
    name = name.lstrip("*")
    if "/" in name or not name.endswith(".csv"):
        out["ok"] = False; out["errors"].append("bad name in SHA256SUMS: " + name); continue
    path = os.path.join(root, name)
    if os.path.isfile(path) and sha(path) == want:
        out["present"].append(name); continue
    tmp = path + ".part"
    try:
        with urllib.request.urlopen(BASE + name, timeout=60) as r, open(tmp, "wb") as fh:
            data = r.read(5_000_000)
            fh.write(data)
        got = sha(tmp)
        if got != want:
            os.remove(tmp); out["ok"] = False; out["errors"].append(name + ": checksum " + got[:12] + " != " + want[:12]); continue
        os.replace(tmp, path); out["fetched"].append(name)
    except Exception as e:
        if os.path.exists(tmp):
            os.remove(tmp)
        out["ok"] = False; out["errors"].append(name + ": " + str(e))
return json.dumps(out)
}

/// Usage: write ##class(CrunchCo.Setup.Loader).LoadAll("/home/irisowner/crunchco/data/dataset")
ClassMethod LoadAll(dir As %String, verbose As %Boolean = 1) As %String
{
    set xdata = ##class(%Dictionary.XDataDefinition).%OpenId($classname()_"||FileMap")
    set spec = xdata.Data.Read(1000000)
    quit ..LoadPy(dir, spec, ..#MAXFILEBYTES, verbose)
}

ClassMethod LoadPy(dir As %String, spec As %String, maxBytes As %Integer, verbose As %Boolean) As %String [ Language = python ]
{
import csv, io, json, os, re, iris

files = json.loads(spec)
root = os.path.realpath(dir)
summary = {"dir": root, "tables": [], "ok": True}
ident = re.compile(r"^[A-Za-z][A-Za-z0-9]*$")

def norm(v):
    v = v.strip()
    return v if v != "" else None

for entry in files:
    table, fname = entry["table"], entry["file"]
    rep = {"file": fname, "table": "SC_Data." + table, "rows": 0, "errors": 0, "unused": []}
    path = os.path.realpath(os.path.join(root, fname))
    if not path.startswith(root + os.sep) or os.path.islink(os.path.join(root, fname)):
        rep["skipped"] = "path outside dataset dir or symlink"; summary["tables"].append(rep); summary["ok"] = False; continue
    if not os.path.isfile(path):
        rep["skipped"] = "file not found"; summary["tables"].append(rep); continue
    if os.path.getsize(path) > maxBytes:
        rep["skipped"] = "file too large"; summary["tables"].append(rep); summary["ok"] = False; continue
    with open(path, newline="", encoding="utf-8-sig") as fh:
        rows = list(csv.reader(fh))
    if not rows:
        rep["skipped"] = "empty"; summary["tables"].append(rep); continue
    header = [h.strip() for h in rows[0]]
    cmap = entry["map"]
    rep["unused"] = [h for h in header if h not in cmap and h not in entry.get("ignore", [])]
    cols, idx = [], []
    for i, h in enumerate(header):
        if h in cmap:
            cols.append(cmap[h]); idx.append(i)
    copies = entry.get("copy", {})
    extra = list(copies.values())
    derive_latlon = "latlon" in entry.get("derive", [])
    if derive_latlon:
        extra += ["latitude", "longitude"]
    allcols = cols + extra
    for c in allcols + [table]:
        if not ident.match(c):
            raise ValueError("bad identifier " + c)
    # Empty CSV cells must become SQL NULL. A bound Python None arrives as an empty
    # string, which IRIS rejects for TIMESTAMP columns, so NULL columns are simply left
    # out of the statement. One prepared statement is cached per set of present columns.
    stmts = {}
    def stmt_for(present):
        key = tuple(present)
        if key not in stmts:
            cs = [allcols[i] for i in present]
            stmts[key] = iris.sql.prepare("INSERT OR UPDATE SC_Data.%s (%s) VALUES (%s)" % (
                table, ",".join('"%s"' % c for c in cs), ",".join("?" * len(cs))))
        return stmts[key]
    bools = set(entry.get("bool", []))
    for r in rows[1:]:
        if not any(x.strip() for x in r):
            continue
        vals = []
        for c, i in zip(cols, idx):
            v = norm(r[i]) if i < len(r) else None
            if c in bools and v is not None:
                v = 1 if v.upper() in ("YES", "Y", "TRUE", "1") else 0
            vals.append(v)
        for src, dst in copies.items():
            vals.append(vals[cols.index(src)] if src in cols else None)
        if derive_latlon:
            lat = lon = None
            co = vals[cols.index("coordinates")] if "coordinates" in cols else None
            if co and "," in co:
                lat, lon = [p.strip() for p in co.split(",", 1)]
            vals += [lat, lon]
        try:
            present = [i for i, v in enumerate(vals) if v is not None]
            stmt_for(present).execute(*[vals[i] for i in present])
            rep["rows"] += 1
        except Exception as e:
            rep["errors"] += 1
            if rep["errors"] <= 3:
                rep.setdefault("firstErrors", []).append(str(e)[:200])
    if rep["errors"]:
        summary["ok"] = False
    summary["tables"].append(rep)
    if verbose:
        print("%-24s %6d rows  %d errors  unused headers: %s" % (rep["table"], rep["rows"], rep["errors"], ",".join(rep["unused"]) or "-"))
return json.dumps(summary)
}

}
