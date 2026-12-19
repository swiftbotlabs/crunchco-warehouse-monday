"""Build the Warehouse Monday report in a running Superset through its REST API, then export it to bi/report.

This is how bi/report was made; you don't need it to use the report (bi/start.sh imports bi/report).
usage: python3 bi/build_report.py [SUPERSET_URL] [IRIS_URI] [--export DIR]
  SUPERSET_URL  default http://127.0.0.1:8088 (admin / BI_ADMIN_PASSWORD, default admin)
  IRIS_URI      how Superset reaches IRIS, default iris://bireader:bireader@crunchco:1972/SC
  --export DIR  write the dashboard export (unzipped, password masked) to DIR
Stdlib only. Re-running replaces the report (same names), so it is safe to repeat.
"""
import http.cookiejar
import io
import json
import os
import re
import shutil
import sys
import urllib.error
import urllib.parse
import urllib.request
import zipfile

ARGS = sys.argv[1:]
EXPORT = ARGS[ARGS.index("--export") + 1] if "--export" in ARGS else None
POS = [a for a in ARGS if a != "--export" and a != EXPORT]
BASE = (POS[0] if POS else "http://127.0.0.1:8088").rstrip("/")
URI = POS[1] if len(POS) > 1 else "iris://bireader:bireader@crunchco:1972/SC"
DB_NAME = "SCO supply chain (IRIS)"
DASH_TITLE = "Sam's supplier calls"
DASH_SLUG = "supplier-calls"

jar = http.cookiejar.CookieJar()
opener = urllib.request.build_opener(urllib.request.HTTPCookieProcessor(jar))
H = {"Content-Type": "application/json", "Referer": BASE}


def api(method, path, body=None, raw=False):
    req = urllib.request.Request(BASE + path, method=method, headers=H,
                                 data=json.dumps(body).encode() if body is not None else None)
    try:
        with opener.open(req, timeout=120) as r:
            data = r.read(50_000_000)
            return r.status, (data if raw else (json.loads(data) if data.strip() else None))
    except urllib.error.HTTPError as e:
        txt = e.read(20000).decode("utf-8", "replace")
        raise SystemExit("%s %s -> %d %s" % (method, path, e.code, txt[:1500]))


def login():
    _, j = api("POST", "/api/v1/security/login", {"username": "admin", "password": os.environ.get("BI_ADMIN_PASSWORD", "admin"),
                                                  "provider": "db", "refresh": False})
    H["Authorization"] = "Bearer " + j["access_token"]
    _, j = api("GET", "/api/v1/security/csrf_token/")
    H["X-CSRFToken"] = j["result"]


def find(kind, col, value):
    q = "(filters:!((col:%s,opr:eq,value:'%s')))" % (col, value.replace("'", "!'"))
    _, j = api("GET", "/api/v1/%s/?q=%s" % (kind, urllib.parse.quote(q)))
    return [r["id"] for r in j["result"]]


def database():
    api("POST", "/api/v1/database/test_connection/", {"database_name": DB_NAME, "sqlalchemy_uri": URI})
    body = {"database_name": DB_NAME, "sqlalchemy_uri": URI, "expose_in_sqllab": True, "allow_dml": False,
            "allow_run_async": False, "allow_file_upload": False, "allow_ctas": False, "allow_cvas": False}
    ids = find("database", "database_name", DB_NAME)
    if ids:
        api("PUT", "/api/v1/database/%d" % ids[0], body)
        return ids[0]
    _, j = api("POST", "/api/v1/database/", body)
    return j["id"]


# ---- datasets: the two read-only views in IRIS, with labels and saved metrics --------------------------------
LABELS = {
    "SupplierShipment": {
        "Shipment": "Shipment", "Supplier": "Supplier", "SupplierType": "Supplier type", "Carrier": "Carrier",
        "PurchaseOrder": "Purchase order", "Parts": "Parts", "Units": "Units", "ValueUSD": "Value $ (purchase cost)",
        "Promised": "Promised (supplier)", "Needed": "Needed (our PO)", "Arrived": "Arrived", "ETA": "ETA",
        "State": "State", "PromiseStatus": "Against the promise", "NeedStatus": "Against our need",
        "DaysLateVsPromise": "Days late vs promise", "DaysLateVsNeed": "Days late vs need"},
    "WhomToCall": {
        "CallRank": "#", "Supplier": "Supplier", "Action": "What to do", "LateTrucksOnRoad": "Late trucks on the road",
        "PastOurNeedDate": "Of them past our need date", "UnitsOnLateTrucks": "Units on them",
        "ValueOnLateTrucks": "$ on them (purchase cost)", "FirstNeedDate": "First needed", "KeptPct": "Kept promise %",
        "NeedPct": "Met our need %", "Delivered": "Deliveries"},
}
METRICS = {
    "SupplierShipment": [
        ("kept_promise", "Kept its promise", "1.0 * SUM(KeptPromise) / NULLIF(SUM(Delivered), 0)", ".1%"),
        ("met_need", "Met our need", "1.0 * SUM(MetNeed) / NULLIF(SUM(Delivered), 0)", ".1%"),
        ("late_vs_promise", "Late vs the supplier's promise", "SUM(LateVsPromise)", ",d"),
        ("late_vs_need", "Late vs our need date", "SUM(LateVsNeed)", ",d"),
        ("deliveries", "Deliveries", "SUM(Delivered)", ",d"),
        ("late_on_road", "Late trucks on the road", "SUM(LateOnRoad)", ",d"),
    ],
    "WhomToCall": [("suppliers", "Suppliers", "COUNT(*)", ",d")],
}


def dataset(db, table):
    ids = find("dataset", "table_name", table)
    if ids:
        ds = ids[0]
        api("PUT", "/api/v1/dataset/%d/refresh" % ds)
    else:
        _, j = api("POST", "/api/v1/dataset/", {"database": db, "schema": "CrunchCo_BI", "table_name": table})
        ds = j["id"]
    _, j = api("GET", "/api/v1/dataset/%d" % ds)
    cols = []
    for c in j["result"]["columns"]:
        cols.append({"id": c["id"], "column_name": c["column_name"], "type": c.get("type"),
                     "verbose_name": LABELS[table].get(c["column_name"]), "is_dttm": False,
                     "filterable": True, "groupby": True})
    have = {m["metric_name"]: m["id"] for m in j["result"]["metrics"]}
    mets = []
    for name, label, expr, fmt in METRICS[table]:
        m = {"metric_name": name, "verbose_name": label, "expression": expr, "d3format": fmt}
        if name in have:
            m["id"] = have[name]
        mets.append(m)
    api("PUT", "/api/v1/dataset/%d?override_columns=false" % ds,
        {"columns": cols, "metrics": mets, "description": "Read-only view CrunchCo_BI.%s in IRIS (SCO data, live)" % table})
    missing = set(LABELS[table]) - {c["column_name"] for c in cols}
    if missing:
        raise SystemExit("dataset %s lacks columns %s" % (table, sorted(missing)))
    return ds


def chart(name, viz, ds, params, dash, desc):
    params = dict(params, viz_type=viz, datasource="%d__table" % ds)
    body = {"slice_name": name, "viz_type": viz, "datasource_id": ds, "datasource_type": "table",
            "params": json.dumps(params), "dashboards": [dash], "description": desc}
    ids = find("chart", "slice_name", name)
    if ids:
        api("PUT", "/api/v1/chart/%d" % ids[0], body)
        return ids[0]
    _, j = api("POST", "/api/v1/chart/", body)
    return j["id"]


def sql_filter(expr):
    return {"expressionType": "SQL", "sqlExpression": expr, "clause": "WHERE"}


NOTE = """### Pick a supplier, see its late deliveries, decide whom to call

**Kept its promise**: delivered by the date the supplier committed to.
**Met our need**: delivered by the date on our purchase order.
Same rules and numbers as the SCO KPIs `SupplierOnTimeDelivery` and `SupplierNeedDateMet` and the Warehouse Monday dashboard.

*Whom to call* ranks every supplier by the dashboard's call rule (both KPIs below their SCO warning
threshold = call now). The supplier filter narrows the other charts; it leaves the ranking whole.

Data: SCO tables in InterSystems IRIS, read live through the read-only login `bireader`."""


def main():
    login()
    db = database()
    ship, whom = dataset(db, "SupplierShipment"), dataset(db, "WhomToCall")
    print("database %d, datasets SupplierShipment=%d WhomToCall=%d" % (db, ship, whom), flush=True)
    ids = find("dashboard", "slug", DASH_SLUG)
    if ids:
        dash = ids[0]
    else:
        _, j = api("POST", "/api/v1/dashboard/", {"dashboard_title": DASH_TITLE, "slug": DASH_SLUG, "published": True})
        dash = j["id"]
    c = {}
    c["kept"] = chart("Kept its promise", "big_number_total", ship, {
        "metric": "kept_promise", "adhoc_filters": [], "header_font_size": 0.4, "subheader_font_size": 0.2, "subtitle_font_size": 0.2,
        "subheader": "delivered by the supplier's date",
        "subtitle": "delivered by the supplier's date", "y_axis_format": ".1%"},
        dash, "SUM(KeptPromise) / SUM(Delivered): SCO KPI SupplierOnTimeDelivery")
    c["need"] = chart("Met our need", "big_number_total", ship, {
        "metric": "met_need", "adhoc_filters": [], "header_font_size": 0.4, "subheader_font_size": 0.2, "subtitle_font_size": 0.2,
        "subheader": "delivered by our PO date",
        "subtitle": "delivered by our PO date", "y_axis_format": ".1%"},
        dash, "SUM(MetNeed) / SUM(Delivered): SCO KPI SupplierNeedDateMet")
    c["road"] = chart("Late trucks on the road", "big_number_total", ship, {
        "metric": "late_on_road", "adhoc_filters": [], "header_font_size": 0.4, "subheader_font_size": 0.2, "subtitle_font_size": 0.2,
        "subheader": "ETA after the promise",
        "subtitle": "ETA after the promise", "y_axis_format": ",d"},
        dash, "Shipments in transit whose ETA is after the committed date")
    c["whom"] = chart("Whom to call", "table", whom, {
        "query_mode": "raw", "all_columns": ["CallRank", "Supplier", "Action", "LateTrucksOnRoad", "PastOurNeedDate",
                                             "UnitsOnLateTrucks", "ValueOnLateTrucks", "FirstNeedDate", "KeptPct", "NeedPct", "Delivered"],
        "order_by_cols": [json.dumps(["CallRank", True])], "row_limit": 100, "adhoc_filters": [],
        "table_timestamp_format": "%a %b %d", "include_search": False, "show_cell_bars": True, "allow_rearrange_columns": False,
        "column_config": {"ValueOnLateTrucks": {"d3NumberFormat": "$,.0f"}, "UnitsOnLateTrucks": {"d3NumberFormat": ",d"},
                          "KeptPct": {"d3NumberFormat": ".1f"}, "NeedPct": {"d3NumberFormat": ".1f"}},
        "conditional_formatting": [
            {"column": "PastOurNeedDate", "operator": ">", "targetValue": 0, "colorScheme": "#E04355"},
            {"column": "NeedPct", "operator": "<", "targetValue": 80, "colorScheme": "#E04355"},
            {"column": "KeptPct", "operator": "<", "targetValue": 80, "colorScheme": "#FCC700"}]},
        dash, "Every supplier, ranked by the Warehouse Monday call rule (CrunchCo_BI.WhomToCall)")
    c["bars"] = chart("Late deliveries by supplier, both measures", "echarts_timeseries_bar", ship, {
        "x_axis": "Supplier", "metrics": ["late_vs_promise", "late_vs_need"], "groupby": [], "adhoc_filters": [],
        "row_limit": 100, "orientation": "horizontal", "show_legend": True, "legendOrientation": "top", "legendType": "plain",
        "show_value": True, "rich_tooltip": True, "x_axis_sort": "late_vs_need", "x_axis_sort_asc": True, "truncateXAxis": True,
        "y_axis_format": ",d", "x_axis_title": "", "y_axis_title": "", "color_scheme": "supersetColors"},
        dash, "Deliveries late against the supplier's promise and against our need date (delivered and in transit)")
    c["late"] = chart("Late deliveries", "table", ship, {
        "query_mode": "raw", "all_columns": ["Supplier", "State", "Parts", "Units", "ValueUSD", "Promised", "Needed",
                                             "Arrived", "ETA", "DaysLateVsPromise", "DaysLateVsNeed", "Carrier",
                                             "PurchaseOrder", "Shipment"],
        "order_by_cols": [json.dumps(["State", False]), json.dumps(["DaysLateVsNeed", False]), json.dumps(["Needed", True])],
        "row_limit": 1000, "server_pagination": False, "page_length": 20, "include_search": True,
        "adhoc_filters": [sql_filter("LateVsPromise = 1 OR LateVsNeed = 1")],
        "table_timestamp_format": "%a %b %d",
        "column_config": {"ValueUSD": {"d3NumberFormat": "$,.0f"}, "Units": {"d3NumberFormat": ",d"}},
        "conditional_formatting": [
            {"column": "DaysLateVsNeed", "operator": ">", "targetValue": 0, "colorScheme": "#E04355"},
            {"column": "DaysLateVsPromise", "operator": ">", "targetValue": 0, "colorScheme": "#FCC700"}]},
        dash, "Shipments late against the promise or our need date; in transit first, then the most days late vs need")
    print("charts", c, flush=True)

    def node(kind, key, parents, meta, children=()):
        return {"type": kind, "id": key, "children": list(children), "parents": parents, "meta": meta}
    P = ["ROOT_ID", "GRID_ID"]
    pos = {"DASHBOARD_VERSION_KEY": "v2",
           "ROOT_ID": node("ROOT", "ROOT_ID", [], {}, ["GRID_ID"]),
           "GRID_ID": node("GRID", "GRID_ID", ["ROOT_ID"], {}, ["ROW-1", "ROW-2", "ROW-3", "ROW-4"]),
           "HEADER_ID": {"id": "HEADER_ID", "type": "HEADER", "meta": {"text": DASH_TITLE}}}
    rows = {"ROW-1": [("MARKDOWN-note", None, 6, 40), ("CHART-kept", "kept", 2, 40), ("CHART-need", "need", 2, 40), ("CHART-road", "road", 2, 40)],
            "ROW-2": [("CHART-whom", "whom", 12, 46)],
            "ROW-3": [("CHART-bars", "bars", 12, 50)],
            "ROW-4": [("CHART-late", "late", 12, 100)]}
    for r, items in rows.items():
        pos[r] = node("ROW", r, P, {"background": "BACKGROUND_TRANSPARENT"}, [i[0] for i in items])
        for key, ck, w, h in items:
            if ck is None:
                pos[key] = node("MARKDOWN", key, P + [r], {"width": w, "height": h, "code": NOTE})
            else:
                _, j = api("GET", "/api/v1/chart/%d" % c[ck])     # the export finds charts in the layout by uuid
                pos[key] = node("CHART", key, P + [r], {"chartId": c[ck], "uuid": j["result"]["uuid"], "width": w,
                                                        "height": h, "sliceName": j["result"]["slice_name"]})
    in_scope = [c[k] for k in ("kept", "need", "road", "bars", "late")]
    filt = [{"id": "NATIVE_FILTER-supplier", "name": "Supplier", "filterType": "filter_select", "type": "NATIVE_FILTER",
             "description": "Pick a supplier: its numbers, late deliveries and trucks",
             "targets": [{"datasetId": ship, "column": {"name": "Supplier"}}],
             "controlValues": {"enableEmptyFilter": False, "defaultToFirstItem": False, "multiSelect": False,
                               "searchAllOptions": False, "inverseSelection": False},
             "defaultDataMask": {"extraFormData": {}, "filterState": {}, "ownState": {}},
             "cascadeParentIds": [], "scope": {"rootPath": ["ROOT_ID"], "excluded": [c["whom"]]},
             "chartsInScope": in_scope, "tabsInScope": []},
            {"id": "NATIVE_FILTER-state", "name": "Delivered or on the road", "filterType": "filter_select", "type": "NATIVE_FILTER",
             "description": "Delivered shipments, or the ones still in transit",
             "targets": [{"datasetId": ship, "column": {"name": "State"}}],
             "controlValues": {"enableEmptyFilter": False, "defaultToFirstItem": False, "multiSelect": False,
                               "searchAllOptions": False, "inverseSelection": False},
             "defaultDataMask": {"extraFormData": {}, "filterState": {}, "ownState": {}},
             "cascadeParentIds": [], "scope": {"rootPath": ["ROOT_ID"], "excluded": [c["whom"], c["kept"], c["need"], c["road"]]},
             "chartsInScope": [c["bars"], c["late"]], "tabsInScope": []}]
    meta = {"native_filter_configuration": filt, "cross_filters_enabled": True, "color_scheme": "supersetColors",
            "refresh_frequency": 0, "timed_refresh_immune_slices": [], "expanded_slices": {}, "label_colors": {},
            "shared_label_colors": [], "default_filters": "{}", "chart_configuration": {},
            "global_chart_configuration": {"scope": {"rootPath": ["ROOT_ID"], "excluded": []}, "chartsInScope": list(c.values())}}
    api("PUT", "/api/v1/dashboard/%d" % dash, {"dashboard_title": DASH_TITLE, "slug": DASH_SLUG, "published": True,
                                               "position_json": json.dumps(pos), "json_metadata": json.dumps(meta)})
    print("dashboard %d: %s/superset/dashboard/%s/" % (dash, BASE, DASH_SLUG), flush=True)
    if EXPORT:
        _, data = api("GET", "/api/v1/dashboard/export/?q=%s" % urllib.parse.quote("!(%d)" % dash), raw=True)
        z = zipfile.ZipFile(io.BytesIO(data))
        if os.path.isdir(EXPORT) and os.listdir(EXPORT):
            if not os.path.isfile(os.path.join(EXPORT, "metadata.yaml")):
                raise SystemExit("refusing to replace %s: not empty and not an earlier export" % EXPORT)
            shutil.rmtree(EXPORT)
        n = 0
        for name in z.namelist():
            rel = name.split("/", 1)[1]                       # drop the dated top folder
            if not rel or name.endswith("/"):
                continue
            dest = os.path.join(EXPORT, rel)
            if not os.path.realpath(dest).startswith(os.path.realpath(EXPORT) + os.sep):
                raise SystemExit("unsafe path in export: " + name)
            os.makedirs(os.path.dirname(dest), exist_ok=True)
            body = z.read(name)
            if rel.startswith("databases/"):                  # where compose's Superset finds IRIS; the importer
                body = re.sub(rb"(?m)^sqlalchemy_uri: .*$",   # sets the real URI from BI_IRIS_URI
                              b"sqlalchemy_uri: iris://bireader:XXXXXXXXXX@crunchco:1972/SC", body)
            with open(dest, "wb") as f:
                f.write(body)
            n += 1
        dash_yaml = [os.path.join(EXPORT, "dashboards", f) for f in os.listdir(os.path.join(EXPORT, "dashboards"))]
        layout = open(dash_yaml[0], encoding="utf-8").read() if len(dash_yaml) == 1 else ""
        n_charts = len(os.listdir(os.path.join(EXPORT, "charts")))
        if not layout or "ROW-N-" in layout or layout.count("chartId:") != n_charts or n_charts != len(c):
            raise SystemExit("export check failed: the layout must place each of the %d charts once (%d placed, %d files)"
                             % (len(c), layout.count("chartId:"), n_charts))
        print("exported %d files to %s (%d charts, each placed once)" % (n, EXPORT, n_charts), flush=True)


if __name__ == "__main__":
    main()
