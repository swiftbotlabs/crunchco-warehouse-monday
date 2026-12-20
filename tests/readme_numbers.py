"""Every number in the README's data sections, re-derived from the running app.

usage: python3 tests/readme_numbers.py [BASE] [--readme README.md] [--tests-log FILE] [--plant]
  BASE         the running container, default http://127.0.0.1:52773 (env CRUNCHCO_USER / CRUNCHCO_PASS,
               default superuser / SYS, the local demo account)
  --tests-log  output of the unit test runner, to check the assertion count the README quotes
  --plant      positive control: plant a wrong number and an unverified number in a copy of the README;
               the check must then FAIL (exit 1)

How it works. The script reads the dashboard API (/crunchco/api/monday), SCO's KPI API and, for numbers the
dashboard does not show (the 958 / 522 split, the demand plan rows of the worked example), plain SQL through
the IRIS Atelier API of the same container. From those it writes each README sentence that carries a number
("CLAIMS") and checks that the README contains it word for word. Then it lists every number in the checked
region (the README from the top to "## Run it", without code blocks, inline code and link targets) that no
claim covers; each must match a named constant (a threshold, an HTTP status, a step number), or the check fails.
Exit code 0 only when every claim is found and no number is left unexplained.
"""
import base64
import json
import os
import re
import sys
import urllib.request
from decimal import Decimal, ROUND_HALF_UP
from datetime import date, timedelta

ARGS = [a for a in sys.argv[1:]]
PLANT = "--plant" in ARGS


def opt(name, default=None):
    if name in ARGS:
        i = ARGS.index(name)
        return ARGS[i + 1]
    return default


BASE = next((a for a in ARGS if a.startswith("http")), "http://127.0.0.1:52773").rstrip("/")
HERE = os.path.dirname(os.path.abspath(__file__))
REPO = os.path.dirname(HERE)
README = opt("--readme", os.path.join(REPO, "README.md"))
AUTH = "Basic " + base64.b64encode(("%s:%s" % (os.environ.get("CRUNCHCO_USER", "superuser"),
                                                os.environ.get("CRUNCHCO_PASS", "SYS"))).encode()).decode()


def get(path):
    req = urllib.request.Request(BASE + path, headers={"Authorization": AUTH, "Accept": "application/json"})
    with urllib.request.urlopen(req, timeout=60) as r:
        return json.loads(r.read(5_000_000))


def sql(query, *params):
    body = json.dumps({"query": query, "parameters": list(params)}).encode()
    req = urllib.request.Request(BASE + "/api/atelier/v1/SC/action/query", data=body, method="POST",
                                 headers={"Authorization": AUTH, "Content-Type": "application/json"})
    with urllib.request.urlopen(req, timeout=60) as r:
        j = json.loads(r.read(5_000_000))
    if j["status"]["errors"]:
        raise SystemExit("SQL error: %s" % j["status"]["errors"])
    return j["result"]["content"]


# ---------- formatting, the way the README writes numbers ----------
def r1(x):
    return str(Decimal(str(x)).quantize(Decimal("0.1"), rounding=ROUND_HALF_UP))


def r2(x):
    return str(Decimal(str(x)).quantize(Decimal("0.01"), rounding=ROUND_HALF_UP))


def n(x):
    return "{:,}".format(int(Decimal(str(x)).quantize(Decimal("1"), rounding=ROUND_HALF_UP)))


def usd(x):
    return "$" + n(x)


def pct(raw, base):
    return r1(Decimal(raw) * 100 / Decimal(base))


def day(iso):
    d = date.fromisoformat(iso[:10])
    return d.strftime("%a %b ") + str(d.day)


# ---------- facts from the running app ----------
m = get("/crunchco/api/monday")
K = {k["name"]: k for k in m["kpis"]}
otd, need = K["SupplierOnTimeDelivery"], K["SupplierNeedDateMet"]
kept, delivered, met = otd["details"]["rawValue"], otd["details"]["baseValue"], need["details"]["rawValue"]
sup = {s["supplier"]: s for s in m["suppliers"]}
A = {}
for a in m["actions"]:
    key = a["area"] if a["area"] not in ("suppliers", "expiry", "orders") else None
    if a["area"] == "suppliers":
        key = a.get("supplier") or "suppliers-group"
    elif a["area"] == "expiry":
        key = "expired" if a["title"].startswith("Pull") else "tooSoon"
    elif a["area"] == "orders":
        key = "overdue" if a["title"].startswith("Ship") else "inTransit"
    A[key] = a
C = {k: a["cost"] for k, a in A.items()}
inv = {r["name"]: r for r in m["inventory"]["items"]}
short = [r for r in m["inventory"]["items"] if r["belowMin"]]
worst = min(short, key=lambda r: r["shippable"] / r["minStock"])
asof = m["asOf"]
asof_d = date.fromisoformat(asof)
hum = m["humidity"]
iss = hum["openIssues"][0] if hum["openIssues"] else {}
drafts = A["stock"]["drafts"]
draft = next(d for d in drafts if d.get("verdict") == "short")      # the one item the re-check still finds short
dcc = next(d for d in drafts if d["item"] == worst["item"])           # the worst on the shelf (Candy Canes): covered
lot = get("/crunchco/api/lots/next/PART003")
lt = m["lateTrucks"]                                 # late-truck reconciliation, from the dashboard API
ol = get("/crunchco/api/outlook")                    # shortage outlook (section 9)
osum = ol["summary"]
osku = {s["part"]: s for s in ol["skus"]}
occ, ogc, ods = osku["PART001"], osku["PART004"], osku["PART008"]   # Candy Canes, Gingerbread Cookies, Dark Chocolate Santas


def shortday(iso):
    d = date.fromisoformat(iso[:10])
    return d.strftime("%b ") + str(d.day)

# numbers the dashboard does not show: plain SQL on SCO's tables in the same container
earlier = sql("SELECT COUNT(*) AS n FROM SC_Data.SupplyShipment WHERE actualTimeOfArrival IS NOT NULL AND "
              "CAST(committedTimeOfArrival AS DATE) < CAST(requestedTimeOfArrival AS DATE)")[0]["n"]
missed_met = sql("SELECT COUNT(*) AS n FROM SC_Data.SupplyShipment WHERE actualTimeOfArrival IS NOT NULL AND "
                 "CAST(committedTimeOfArrival AS DATE) < CAST(requestedTimeOfArrival AS DATE) AND "
                 "CAST(actualTimeOfArrival AS DATE) > CAST(committedTimeOfArrival AS DATE) AND "
                 "CAST(actualTimeOfArrival AS DATE) <= CAST(requestedTimeOfArrival AS DATE)")[0]["n"]
plan = {}
for r in sql("SELECT productId, startDate, timeFrameDays, quantity FROM SC_Data.DemandPlan WHERE locationId = ?",
             m["warehouse"]):
    s = date.fromisoformat(r["startDate"][:10])
    for d in (asof_d, asof_d + timedelta(days=1)):
        if s <= d < s + timedelta(days=int(r["timeFrameDays"])):
            plan[(r["productId"], d)] = (int(r["quantity"]), int(r["timeFrameDays"]))
price = {r["productId"]: Decimal(str(r["p"])) for r in sql(
    "SELECT productId, SUM(value) / SUM(quantity) AS p FROM SC_Data.SalesOrderLine GROUP BY productId")}
bom = {(r["productId"], r["itemId"]): int(r["quantity"]) for r in sql("SELECT productId, itemId, quantity FROM SC_Data.BOM")}
pname = {r["uid"]: r["name"] for r in sql("SELECT uid, name FROM SC_Data.Product")}
due_next = sql("SELECT COUNT(*) AS n, SUM(orderValue) AS v FROM SC_Data.SalesOrder WHERE orderStatus IN ('Open','PartialShip') "
               "AND committedShipDate >= ? AND committedShipDate < ?", asof, str(asof_d + timedelta(days=1)))[0]

# the worked example of entry 3 (Candy Canes), recomputed from the plan rows
cc = "PART001"
cc_uses = sorted((p, q) for (p, i), q in bom.items() if i == cc and (p, asof_d) in plan)
rate = {p: Decimal(plan[(p, asof_d)][0]) / plan[(p, asof_d)][1] for p, _ in cc_uses}
cc_need = sum(rate[p] * q for p, q in cc_uses)
d1 = asof_d + timedelta(days=1)


def rate_txt(p, d):
    q, t = plan[(p, d)]
    v = Decimal(q) / t
    return str(int(v)) if v == int(v) else ("%d/%d" % (q, t) if t == 7 else r2(v))


# baskets that need a part that is short on day 1 (the API names those parts; the plan and BOM give the rest)
short_d1 = [r["item"] for r in m["inventory"]["items"] if r["name"].split(" (")[0] in C["stock"]["deadlineLabel"]]
blk = sorted({p for (p, i) in bom if i in short_d1 and (p, d1) in plan})
blk_sum = sum(Decimal(plan[(p, d1)][0]) / plan[(p, d1)][1] * price[p] for p in blk)


def wk(w):
    return str(int(w["week"][-2:]))


weeks = m["supplierWeeks"]
group = [s for s in m["suppliers"] if s["supplier"] not in ("Golden Oven Bakery", "Prairie Crunch Snacks")]
cubes = len([f for f in os.listdir(os.path.join(REPO, "src/CrunchCo/BI")) if f.endswith("Cube.cls")])
smoke_checks = len(re.findall(r"^check ", open(os.path.join(REPO, "scripts/smoke.sh")).read(), re.M))


# ---------- the claims: README text with the numbers filled in from the facts above ----------
o, cu = A["overdue"], C["overdue"]
st, cs = A["stock"], C["stock"]
go, pc, grp = C["Golden Oven Bakery"], C["Prairie Crunch Snacks"], C["suppliers-group"]
ex, ts, it = C["expired"], C["tooSoon"], C["inTransit"]
hc = C["humidity"]
go_s, pc_s = sup["Golden Oven Bakery"], sup["Prairie Crunch Snacks"]
nships = lambda c: re.match(r"(\d+) shipment", c["math"][0]).group(1)
CLAIMS = [
    ("as-of date", "today is **%s** in the contest data; the demo clock is %s that morning" % (
        asof_d.strftime("%A ") + str(asof_d.day) + asof_d.strftime(" %B %Y"), hum["demoClock"][11:16])),
    ("TL;DR kept", "**%s%%**, %s of %s" % (pct(kept, delivered), n(kept), n(delivered))),
    ("TL;DR need", "**%s%%**, %s of %s" % (pct(met, delivered), n(met), n(delivered))),
    ("3 weeks", "lots that expire within %d weeks" % (m["minShelfLifeDays"] // 7)),
    ("cubes and KPIs", "%d cubes, %d SCO KPIs" % (cubes, len(m["kpis"]))),
    ("TL;DR cost", "the %d overdue store orders are %s baskets and **%s**, and %s of them are due at the stores today" % (
        m["lateOrders"]["overdueCount"], n(cu["units"]), usd(cu["usd"]), re.match(r"(\d+) are due", cu["deadlineLabel"]).group(1))),
    ("TL;DR stock", "up to **%s baskets a day (%s a day)** can't be built from %s" % (n(cs["units"]), usd(cs["usd"]), day(cs["deadline"]))),
    ("TL;DR expiry", "**%s units** (%s at purchase cost) expire within a week, the first lot on %s" % (n(ts["units"]), usd(ts["usd"]), day(ts["deadline"]))),
    ("review question", "%s%% or %s%%?" % (pct(kept, delivered), pct(met, delivered))),
    ("review kept", "**%s of %s = %s%%**" % (n(kept), n(delivered), pct(kept, delivered))),
    ("review need", "**%s of %s = %s%%**" % (n(met), n(delivered), pct(met, delivered))),
    ("958 / 522", "in %s of the %s deliveries the supplier committed to a date earlier than the one we asked for, and %s of those missed" % (
        n(earlier), n(delivered), n(missed_met))),
    ("both missers", "(Golden Oven Bakery %s%% / %s%%, Prairie Crunch Snacks %s%% / %s%%)" % (
        r1(go_s["keptPct1"]), r1(go_s["needPct1"]), r1(pc_s["keptPct1"]), r1(pc_s["needPct1"]))),
    ("tests pin", "pin %s and %s of %s" % (n(kept), n(met), n(delivered))),
    ("cost row orders", "| %d | Ship %d overdue store orders | %s baskets | %s store order value | today: %s; %d more orders (%s) join tomorrow |" % (
        o["rank"], m["lateOrders"]["overdueCount"], n(cu["units"]), usd(cu["usd"]), cu["deadlineLabel"], due_next["n"], usd(due_next["v"]))),
    ("cost row humidity", "| %d | Damp air at the docks | %s cookie and candy units | %s at purchase cost (upper bound: the data has no bin locations) | %s %s, when the damp air arrives |" % (
        A["humidity"]["rank"], n(hc["units"]), usd(hc["usd"]), day(hc["deadline"]), hc["deadline"][11:16])),
    ("cost row stock", "| %d | %d items below minimum stock | up to %s baskets a day can't be built | %s a day in basket sales | %s: %s |" % (
        st["rank"], len(short), n(cs["units"]), usd(cs["usd"]), day(cs["deadline"]), cs["deadlineLabel"])),
    ("cost row Golden Oven", "| %d | Call Golden Oven Bakery | %s units on %s late trucks | %s at purchase cost | %s: %s |" % (
        A["Golden Oven Bakery"]["rank"], n(go["units"]), nships(go), usd(go["usd"]), day(go["deadline"]), go["deadlineLabel"])),
    ("cost row Prairie", "| %d | Call Prairie Crunch Snacks | %s units on %s late trucks | %s at purchase cost | overdue: %s |" % (
        A["Prairie Crunch Snacks"]["rank"], n(pc["units"]), nships(pc), usd(pc["usd"]), pc["deadlineLabel"])),
    ("cost row group", "| %d | Ask %d suppliers for dates they can keep | %s units on %s late trucks | %s at purchase cost | overdue: %s |" % (
        A["suppliers-group"]["rank"], len(group), n(grp["units"]), nships(grp), usd(grp["usd"]), grp["deadlineLabel"])),
    ("cost row expired", "| %d | Pull %s expired units | %s expired units | %s at purchase cost, already written off | today, %s |" % (
        A["expired"]["rank"], n(m["inventory"]["totals"]["expired"]), n(ex["units"]), usd(ex["usd"]), ex["deadlineLabel"])),
    ("cost row too soon", "| %d | %s units expire before Jan 1 | %s units expire within a week | %s at purchase cost | %s %s: %s |" % (
        A["tooSoon"]["rank"], n(m["inventory"]["totals"]["tooSoon"]), n(ts["units"]), usd(ts["usd"]), day(ts["deadline"]), ts["deadline"][11:16], ts["deadlineLabel"])),
    ("cost row in transit", "| %d | Warn stores about %d late deliveries | %s baskets arriving late | %s store order value | today: %s |" % (
        A["inTransit"]["rank"], m["lateOrders"]["inTransitLateCount"], n(it["units"]), usd(it["usd"]), it["deadlineLabel"])),
    ("worked example rank", "Worked by hand, entry %d:" % st["rank"]),
    ("worked example uses", "Candy Canes go into the %s (x%d, planned %d in %d days = %s a day) and the %s (x%d, %d in %d days = %s a day), so the plan uses %s a day; %d on hand" % (
        pname[cc_uses[0][0]], cc_uses[0][1], plan[(cc_uses[0][0], asof_d)][0], plan[(cc_uses[0][0], asof_d)][1], rate_txt(cc_uses[0][0], asof_d),
        pname[cc_uses[1][0]], cc_uses[1][1], plan[(cc_uses[1][0], asof_d)][0], plan[(cc_uses[1][0], asof_d)][1], rate_txt(cc_uses[1][0], asof_d),
        r2(cc_need), inv["Candy Canes (12 ct)"]["shippable"])),
    ("worked example baskets", " + ".join("%s x $%s" % (rate_txt(p, d1), r2(price[p])) for p in blk) + " = $%s a day" % "{:,}".format(Decimal(r2(blk_sum)))),
    ("smoke count", "checks %d things over HTTP" % smoke_checks),
    ("tiles", "**%s %d %s, %s**" % (asof_d.strftime("%a"), asof_d.day, asof_d.strftime("%b %Y"), hum["demoClock"][11:16])),
    ("tile kept", "**%s%%** (%s of %s deliveries came by the date the supplier committed)" % (pct(kept, delivered), n(kept), n(delivered))),
    ("tile need", "**%s%%** (%s of %s came by the date our purchase order asked for)" % (pct(met, delivered), n(met), n(delivered))),
    ("tile expiring", "**%d%%** (%s of %s units expire before Jan 1; stores need %d days), **%d** late store orders, **%d** inbound" % (
        K["ExpiringInventoryPct"]["value"], n(K["ExpiringInventoryPct"]["details"]["rawValue"]), n(K["ExpiringInventoryPct"]["details"]["baseValue"]),
        m["minShelfLifeDays"], K["LateSalesOrders"]["value"], K["InboundShipmentsLate"]["value"])),
    ("tile humidity", "(**%d%%**, alert at %d%%)" % (K["WarehouseDampRisk"]["value"], hum["threshold"])),
    ("list 1", "%d. Ship %d overdue store orders (%s)." % (o["rank"], m["lateOrders"]["overdueCount"], usd(m["lateOrders"]["overdueValue"]))),
    ("list 2", "%d. Damp air at the docks %s %s to %s %s (est. %d%% RH)" % (
        A["humidity"]["rank"], day(iss["start"]), iss["start"][11:16], day(iss["end"]), iss["end"][11:16], iss["peakDockRH"])),
    ("list 3", "%d. %d items below minimum stock (worst: Candy Canes, %d shippable vs %d)" % (st["rank"], len(short), worst["shippable"], worst["minStock"])),
    ("list 4-5", "%d. and %d. Call Golden Oven Bakery (kept %s%% of its promises, %s%% came by our need date) and Prairie Crunch Snacks (%s%%, %s%%)" % (
        A["Golden Oven Bakery"]["rank"], A["Prairie Crunch Snacks"]["rank"], r1(go_s["keptPct1"]), r1(go_s["needPct1"]), r1(pc_s["keptPct1"]), r1(pc_s["needPct1"]))),
    ("list 6", "%d. Ask the other four suppliers for delivery dates they can keep: they kept only %s-%s%% of their promises, but %s-%s%% still came" % (
        A["suppliers-group"]["rank"], r1(min(s["keptPct1"] for s in group)), "{:g}".format(max(s["keptPct1"] for s in group)),
        r1(min(s["needPct1"] for s in group)), r1(max(s["needPct1"] for s in group)))),
    ("list 7-9", "%d. to %d. Pull %s expired units; mark down the %s units that expire before Jan 1; warn stores about %d late deliveries." % (
        A["expired"]["rank"], A["inTransit"]["rank"], n(m["inventory"]["totals"]["expired"]), n(m["inventory"]["totals"]["tooSoon"]), m["lateOrders"]["inTransitLateCount"])),
    ("list cost line", "(for the overdue orders: %s baskets, %s, today)" % (n(cu["units"]), usd(cu["usd"]))),
    ("draft PO", "**Draft PO: %s x %s** creates purchase order `%s` (status Draft, %s units, from %s" % (
        n(draft["quantity"]), draft["name"], draft["uid"], n(draft["quantity"]), draft["supplier"])),
    ("thresholds", "with the %d%% / %d%% thresholds" % (otd["warning"], otd["watching"])),
    ("65% line", "with the %d%% line" % hum["threshold"]),
    ("as-of day", "stay at %d %s" % (asof_d.day, asof_d.strftime("%b"))),
    ("section 1 958", "In %s of the %s delivered shipments the supplier committed" % (n(earlier), n(delivered))),
    ("section 1 head", "Contest data, %s delivered shipments" % n(delivered)),
    ("section 1 kept", "**%s%%** (%s)" % (pct(kept, delivered), n(kept))),
    ("section 1 need", "**%s%%** (%s)" % (pct(met, delivered), n(met))),
    ("weeks", "promises kept fell from %d%% (week %s) to %s (week %s, the week of the snapshot), while deliveries by our need date went %s." % (
        weeks[0]["keptPct"], wk(weeks[0]), ", ".join("%d%%" % w["keptPct"] for w in weeks[1:-1]) + " and %d%%" % weeks[-1]["keptPct"],
        wk(weeks[-1]), ", ".join("%d%%" % w["needPct"] for w in weeks))),
    ("missers below", "below %d%% on both (Golden Oven Bakery, Prairie Crunch Snacks)" % otd["warning"]),
    ("others below", "below %d%% on promises only" % otd["warning"]),
    ("KPI thresholds", "watch below %d%%, act below %d%%. SCO rounds the value (%d and %d)" % (otd["watching"], otd["warning"], otd["value"], need["value"])),
    ("inbound issues", "SCO creates one issue per shipment (%d)" % K["InboundShipmentsLate"]["value"]),
    ("lot example", '"lot":{"lotId":"%s","quantity":%d,"expirationDate":"%s","daysToExpiry":%d' % (
        lot["lot"]["lotId"], lot["lot"]["quantity"], lot["lot"]["expirationDate"], lot["lot"]["daysToExpiry"])),
    ("lot skipped", '"skipped":{"expired":{"lots":%d,"quantity":%d},"tooSoon":{"lots":%d,"quantity":%d}}' % (
        lot["skipped"]["expired"]["lots"], lot["skipped"]["expired"]["quantity"], lot["skipped"]["tooSoon"]["lots"], lot["skipped"]["tooSoon"]["quantity"])),
    ("lot next", '"nextLots":[{"expirationDate":"%s","quantity":%d,...},{"expirationDate":"%s","quantity":%d,...}]' % (
        lot["nextLots"][0]["expirationDate"], lot["nextLots"][0]["quantity"], lot["nextLots"][1]["expirationDate"], lot["nextLots"][1]["quantity"])),
    ("ship cutoff", "the cutoff is **%s**" % m["shipCutoff"]),
    ("min days", "`minDays = %d` (%d weeks)" % (m["minShelfLifeDays"], m["minShelfLifeDays"] // 7)),
    ("demo spell", "peaking at an estimated %d%% dock RH" % iss["peakDockRH"]),
    ("dock temp", "a dock temperature of **%s" % ("{:g}".format(hum["dockTempC"]))),
    ("threshold", "**Threshold: %d%% dock RH**" % hum["threshold"]),
    ("severe", "**Severe: %d%%**" % hum["severe"]),
    ("draft section 6", "**Draft PO: %s x %s** (one per item" % (n(draft["quantity"]), draft["name"])),
    ("section 7 control", "70 Candy Canes at %s a day run short on day 1" % r2(cc_need)),
]
# the supplier table of section 1, one row per supplier, from the two KPI breakdowns
for s_ in m["suppliers"]:
    CLAIMS.append(("supplier " + s_["supplier"], "| %s | %s%% (%s of %s) | %s%% (%s) |" % (
        s_["supplier"], r1(s_["keptPct1"]), n(s_["kept"]), n(s_["delivered"]), r1(s_["needPct1"]), n(s_["needMet"]))))
cut = date.fromisoformat(m["shipCutoff"])
long_day = "%s %d %s %d" % (asof_d.strftime("%A"), asof_d.day, asof_d.strftime("%B"), asof_d.year)
CLAIMS += [
    ("old definition", "measured against the requested date (%s%%)" % pct(met, delivered)),
    ("cutoff day", "a lot that expires on %s %d still ships" % (cut.strftime("%b"), cut.day)),
    ("snapshot day", "a snapshot of %s" % long_day),
    ("snapshot stock", "next to the %d %s stock" % (asof_d.day, asof_d.strftime("%B"))),
    ("demo clock", "the demo clock, %s %d %s %d %s" % (asof_d.strftime("%a"), asof_d.day, asof_d.strftime("%b"), asof_d.year, hum["demoClock"][11:16])),
    ("demo clock 2", "lined up with %d %s %s" % (asof_d.day, asof_d.strftime("%b"), hum["demoClock"][11:16])),
]
if opt("--tests-log"):
    t = re.search(r"CRUNCHCO TESTS: (\d+) assertions passed, (\d+) failed", open(opt("--tests-log"), errors="replace").read())
    if not t or t.group(2) != "0":
        raise SystemExit("FAIL: the tests log has no clean CRUNCHCO TESTS line")
    CLAIMS.append(("assertion count", "%s assertions, exit code 0" % t.group(1)))
CLAIMS.append(("smoke count, Tests", "(%d checks; the write-back checks" % smoke_checks))

# measured numbers that the running app can't re-derive come from committed records, which must be clean
rec = open(os.path.join(HERE, "install-time.txt"), encoding="utf-8").read()
f = dict(re.findall(r"^(date|commit|machine|image cache|dataset): (.*)$", rec, re.M))
m_ = re.search(r"^PULL (\d+) s\nBUILD\+START rc=0 (\d+) s\nHEALTH 200 (\d+) s\nTOTAL (\d+) s \((\d+) min (\d+) s\)$", rec, re.M)
mach = re.match(r"(\S+), (\d+) vCPU \(.*\), (\d+) GB RAM; podman version ([\d.]+);", f.get("machine", ""))
ds = re.match(r"already in data/dataset \((\d+) files", f.get("dataset", ""))
if not (m_ and mach and ds and f.get("image cache", "").startswith("empty")):
    raise SystemExit("FAIL: tests/install-time.txt is not a clean empty-store record")
pull, build, health, total, mins, secs = (int(x) for x in m_.groups())
if pull + build + health != total or mins * 60 + secs != total:
    raise SystemExit("FAIL: tests/install-time.txt does not add up")
CLAIMS += [
    ("install time, command", "# %d min %d s on a clean machine (measured, below)" % (mins, secs)),
    ("install time", "the whole install took **%d min %d s** from the command to a healthy dashboard: %d s to pull the SCO image, "
                     "%d s to build and start, %d s until the health check answered (measured %s with" % (mins, secs, pull, build, health, f["date"])),
    ("install machine", "on an %s VM with %s vCPU and %s GB RAM, podman %s; the %s dataset files were already in" % (mach.group(1), mach.group(2), mach.group(3), mach.group(4), ds.group(1))),
]
e2e = re.search(r"^E2E PASSED: (\d+) checks$", open(os.path.join(HERE, "e2e", "recorded-run.txt"), encoding="utf-8").read(), re.M)
if not e2e:
    raise SystemExit("FAIL: tests/e2e/recorded-run.txt has no E2E PASSED line")
CLAIMS.append(("e2e count", "(%s checks, [recorded run](tests/e2e/recorded-run.txt))" % e2e.group(1)))
bi = re.search(r"^BI E2E PASSED: (\d+) checks$", open(os.path.join(HERE, "e2e", "bi-recorded-run.txt"), encoding="utf-8").read(), re.M)
if not bi:
    raise SystemExit("FAIL: tests/e2e/bi-recorded-run.txt has no BI E2E PASSED line")
CLAIMS += [
    ("BI e2e count", "(%s checks, [recorded run](tests/e2e/bi-recorded-run.txt))" % bi.group(1)),
    ("BI top row", "kept its promise **%s%%** and met our need **%s%%**, and the **%d** trucks still on the road that are past the date the supplier promised" % (
        pct(kept, delivered), pct(met, delivered), lt["pastPromise"])),
    ("BI header 27", "header\ndashboard also shows **%d** past the date *we* asked for" % lt["pastNeedDate"]),
]

# late-truck reconciliation (23 vs 27) and the shortage outlook (section 9), re-derived from the running app
go_n, pc_n, grp_n = nships(go), nships(pc), nships(grp)
CLAIMS += [
    ("late q title", "are late — %d or %d?" % (lt["pastNeedDate"], lt["pastPromise"])),
    ("late q need cell", "the header KPI `InboundShipmentsLate` (\"Inbound arriving late\") | **%d** |" % lt["pastNeedDate"]),
    ("late q promise cell", "and the Superset report) | **%d** |" % lt["pastPromise"]),
    ("late q both", "**%d trucks are both.**" % lt["both"]),
    ("late q split", "**%d** are late to us while still within the supplier's (later) promise, and **%d** broke the promise but still arrive by the date we asked for — so **%d = %d + %d** and **%d = %d + %d**." % (
        lt["needOnly"], lt["promiseOnly"], lt["pastNeedDate"], lt["both"], lt["needOnly"], lt["pastPromise"], lt["both"], lt["promiseOnly"])),
    ("whom-to-call note", "(%s + %s + %s = **%d**, the \"whom to call\" measure); the header KPI counts **%d** past the date **we** asked for." % (
        go_n, pc_n, grp_n, lt["pastPromise"], lt["pastNeedDate"])),
    ("objection reconcile", "%d trucks are in transit past the date **we** asked for (SCO KPI `InboundShipmentsLate`); %d are past the date the **supplier** promised (the \"whom to call\" count). %d are both: **%d = %d + %d**, **%d = %d + %d**." % (
        lt["pastNeedDate"], lt["pastPromise"], lt["both"], lt["pastNeedDate"], lt["both"], lt["needOnly"], lt["pastPromise"], lt["both"], lt["promiseOnly"])),
    ("objection impact", "**%d** open store orders (%d baskets, **%s**) across **all %d stores** can't ship from stock on hand for %d SKUs, and the stock is on **%d** inbound trucks already past their ETA." % (
        osum["ordersWaiting"], osum["baskets"], usd(osum["value"]), osum["stores"], osum["skus"], osum["overdueTrucks"])),
    ("tile 23 link", "[%d are also past the supplier's promise]" % lt["pastPromise"]),
    ("outlook onhand", "| Shippable on hand | %d | %d | %d |" % (occ["onHand"], ogc["onHand"], ods["onHand"])),
    ("outlook demand", "| Open-order demand | %d | %d | %d |" % (occ["openOrderDemand"], ogc["openOrderDemand"], ods["openOrderDemand"])),
    ("outlook shortby", "| Short by (from inbound) | %d | %d | %d |" % (occ["unitsFromInbound"], ogc["unitsFromInbound"], ods["unitsFromInbound"])),
    ("outlook waiting", "| Open orders waiting | %d | %d | %d |" % (occ["ordersWaiting"], ogc["ordersWaiting"], ods["ordersWaiting"])),
    ("outlook firstshort", "| First shelf runs short | %s | %s | %s |" % (shortday(occ["firstShortDate"]), shortday(ogc["firstShortDate"]), shortday(ods["firstShortDate"]))),
    ("outlook prose", "**%d open store orders — %d baskets, %s, all %d stores — can't ship from stock on hand**" % (
        osum["ordersWaiting"], osum["baskets"], usd(osum["value"]), osum["stores"])),
    ("outlook trucks", "of **%d** inbound shipments in transit, **%d** are already past their ETA, and **%d** of those carry one of the three short parts" % (
        osum["inTransitTrucks"], osum["overdueTrucks"], osum["overdueTrucksForShortParts"])),
    ("late q test", "pins %d/%d/%d/%d/%d three ways" % (
        lt["pastNeedDate"], lt["pastPromise"], lt["both"], lt["needOnly"], lt["promiseOnly"])),
    ("outlook intro", "The dashboard's \"%d items below minimum stock\" entry answers" % len(short)),
]

# TL;DR "start here" line (shortage outlook) and the Tableau extract counts (rows of the committed CSV export)
def csv_rows(name):
    with open(os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "bi", "tableau", name), encoding="utf-8") as f:
        return sum(1 for _ in f) - 1
CLAIMS += [
    ("tableau extract", "(%d suppliers, %s shipments)" % (csv_rows("WhomToCall.csv"), "{:,}".format(csv_rows("SupplierShipment.csv")))),
]

# the re-check before a draft PO (section 6) and the options of the outlook (section 9), from the running app
def rc_line(rc):
    return "%s + %s - %s = %s against a minimum of %s" % (n(rc["shippable"]), n(rc["inboundOnTime"]), n(rc["owedToOpenOrders"]), n(rc["projectedLow"]), n(rc["minStock"]))


def rc_row(d):
    rc = d["recheck"]
    res = "covered: no PO" if d["verdict"] == "covered" else "short by %s: **Draft PO %s**" % (n(rc["minStock"] - rc["projectedLow"]), n(d["quantity"]))
    return "| %s | %s | %s | %s | %s | %s | %s |" % (d["name"], n(rc["shippable"]), n(rc["inboundOnTime"]), n(rc["owedToOpenOrders"]), n(rc["projectedLow"]), n(rc["minStock"]), res)


def shortday2(iso):
    return shortday(iso) if iso else "on the road"


oc = occ["options"]
ocl = {x["kind"]: x for x in oc["list"]}
GEN = {
    "RECHECK_CC": rc_line(dcc["recheck"]),
    "RECHECK_HEAD": "| Item | Shelf | + trucks due by %s | - open orders | = projected | Minimum | Result |" % shortday(dcc["requestedDelivery"]),
    "RECHECK_ROWS": "\n".join(rc_row(d) for d in drafts),
    "OPTIONS_CC": "\n".join(["| Option | Stock here | Extra spend | On time, late trucks tomorrow | On time, %d more days | Beats waiting if they slip |" % oc["whatIfDelayDays"],
                             "|---|---|---|---|---|---|"] + [
        "| %s | %s | %s | %s of %s | %s of %s | %s |" % (x["label"], shortday2(x["arrives"]), usd(x["extraSpendUsd"]), x["onTimeBestCase"], x["savable"], x["onTimeIfLate"], x["savable"],
                                                     "-" if x["kind"] == "wait" else ("%d+ more days" % x["breakEvenDelayDays"] if x["breakEvenDelayDays"] != "" else "not within 21 days"))
        for x in oc["list"]] + ["", "%d of its %d waiting orders are already past their committed ship date: late in every option." % (ocl["wait"]["alreadyLate"], ocl["wait"]["orders"])]),
    "OPTIONS_TRIGGER": oc["why"].split(". ", 1)[1].split(" " + str(ocl["wait"]["alreadyLate"]) + " order")[0] if ". " in oc["why"] else oc["why"],
}
# the opening list of the README ("What the screen tells Sam this morning"), every line from the running app
sups2 = [A[k] for k in sorted((k for k in A if A[k]["area"] == "suppliers" and A[k].get("supplier")), key=lambda k: A[k]["rank"])]
sp = {r["supplier"]: r for r in m["suppliers"]}
be = min(x["breakEvenDelayDays"] for x in oc["list"] if x["kind"] != "wait" and x["breakEvenDelayDays"] != "")
GEN["SAM_LIST"] = "\n".join([
    "1. **%s.** They missed the ship date we committed to; the lot API says which lot to pack for each." % A["overdue"]["title"],
    "2. **%s.** Keep the dock doors shut and move cookies and candy canes away from them; the alert is an SCO Issue that Sam closes with one click and a note." % A["humidity"]["title"],
    "3. **No purchase order for %s.** It is below its minimum, but the trucks due by %s cover the open orders: %s. An order placed anyway gets HTTP 409 COVERED_BY_INBOUND and nothing is written." % (
        dcc["name"], shortday(dcc["requestedDelivery"]), GEN["RECHECK_CC"]),
    "4. **Draft one purchase order: %s x %s** from %s, written into SCO and read back through SCO's own API." % (n(draft["quantity"]), draft["name"], draft["supplier"]),
    "5. **Chase %s instead of paying for a rush.** %s open store orders can't ship from the shelf until trucks arrive; for %s, waiting keeps as many orders on time as reordering or rushing unless the late trucks slip %d more days." % (
        oc["lateSupplier"], n(osum["ordersWaiting"]), dcc["name"], be),
    "6. **Call %s and %s:** they miss both their own promises and the dates we asked for (%s%% / %s%% and %s%% / %s%%)." % (
        sups2[0]["supplier"], sups2[1]["supplier"], sp[sups2[0]["supplier"]]["keptPct1"], sp[sups2[0]["supplier"]]["needPct1"],
        sp[sups2[1]["supplier"]]["keptPct1"], sp[sups2[1]["supplier"]]["needPct1"]),
])
CLAIMS += [("sam list %d" % i, r) for i, r in enumerate(GEN["SAM_LIST"].split("\n"))]
_modver = re.search(r"<Version>([^<]+)</Version>", open(os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "module.xml")).read()).group(1)
CLAIMS += [("IPM version (module.xml)", "community package registry (IPM, version %s)" % _modver)]
if "--emit" in ARGS:
    print(GEN[opt("--emit")])
    sys.exit(0)
CLAIMS += [("re-check objection", "For Candy Canes that is %s, so no PO" % GEN["RECHECK_CC"]),
           ("re-check head", GEN["RECHECK_HEAD"])] + [("re-check row %d" % i, r) for i, r in enumerate(GEN["RECHECK_ROWS"].split("\n"))] + \
          [("options row %d" % i, r) for i, r in enumerate(GEN["OPTIONS_CC"].split("\n")) if r and not r.startswith("|---")] + \
          [("options trigger", "with a trigger: " + GEN["OPTIONS_TRIGGER"])]

# constants: numbers in the checked region that are not data. Each says what it is.
CONSTANTS = [
    (r"^\| \d \| (Supplier on-time KPI|Next-expiring lot API|Humidity alerts|Warehouse dashboard)", "task numbers of the contest"),
    (r"\b400/404\b", "HTTP status codes"),
    (r"\| (400|401|404) \|", "HTTP status codes in the error table"),
    (r"quantity is above 0", "lot rule"),
    (r"CC BY 4\.0", "data licence"),
    (r"December 2020|90%\+ RH", "demo weather year; why outdoor RH is the wrong signal"),
    (r"the Task 1 KPI", "task number"),
    (r"within the next 7 days", "the one-week window of the too-close-to-ship cost (Cost.TooSoon)"),
    (r"\b6 assertions fail\.", "result of the planted control run (BOM quantity left out)"),
    (r"(?:^|\s)[1-7]\. \*\*", "step numbers of the demo script"),
    (r"###? \d\. ", "section numbers"),
    (r"\(external BI, section 8\)", "section number"),
    (r"\[DPI-I-772\]", "idea id"),
    (r"Sam's Monday morning, \d:\d\d", "video length (YouTube)"),
    (r"#\d\d\d\b", "bug report numbers"),
    (r"\b2026\.1-1\.7\.3\b", "SCO version"),
    (r"HTTP 500", "HTTP status"),
    (r"\b1-64\b", "item id length rule"),
    (r"`(asOf|minDays) = [^`]+`", "API defaults (checked as claims)"),
    (r"\b(\d+)/(\d+) x \$", "worked example (checked as a claim)"),
    (r"\(x\d, ", "BOM quantities of the worked example (checked as a claim)"),
    (r"\b0-365\b", "minDays range"),
    (r"open-meteo-harrisburg-dec2020-replay\.json|8-14 December 2020|8-14 December 2026|11 Dec 2020|by 6 years", "the demo weather file and its re-dating"),
    (r"8-14 December of 2017-2025; six of those nine years", "weather history we looked at (Open-Meteo archive, not app data)"),
    (r"Sat 12 Dec 10:00 to Sun 13 Dec 10:00", "the demo damp spell (checked as a claim in the list)"),
    (r"48 h\b|next 48 h|the 48 h", "dashboard horizon setting"),
    (r"\b13 °C\b|e_s\(13 °C\)|100 × e_s|capped at 100%", "dock temperature setting and the Magnus formula"),
    (r"\b3 or more consecutive hours", "humidity rule setting"),
    (r"sets severity 3 \(else 2\)\. Urgency is 3 if the spell starts within 12 h, 2 within 36 h, else 1", "issue severity / urgency rules"),
    (r"CallInterval=3600|every hour|1 MB response cap|once per 30 s", "production settings"),
    (r"2026-12-06", "the date the live forecast was recorded"),
    (r"x:443|\.\.\.:444|ERROR #6059", "error signature examples"),
    (r"last\s+7 days|last 24 h|watch 1, act 5|watch 10%, act 25%|watch 65%, act 80%|within 21 days", "KPI windows and thresholds (kpi/*.json)"),
    (r"3 errors|one group of 3", "test fixture"),
    (r"\(rounded up to 10\)|512 characters|at 400|cap notes at 400|1-400 characters|at most 4 KB|\(`413`\)|20 write-backs|\(`429`\)|\(`415`|`403 FORBIDDEN`|`403 CROSS_ORIGIN`|`405`|`401`|502 SCO_DID_NOT_CLOSE", "write-back limits and status codes"),
    (r"Until 19 December|19 December", "date of a change"),
    (r"\b(\d+) x Candy Canes", "draft PO (checked as a claim)"),
    (r"2 trucks are needed|3 of the 7 trucks|9 of the 13 trucks|these 15 lots|40 are already past|7 are due at the store, 11 are already late there", "cost labels (checked as claims)"),
    (r"entries 4.6", "cross-reference to the whom-to-call dashboard entries 4-6"),
    (r"data resets every 6 hours", "online demo reset interval (demo/units/wm-demo-reset.timer)"),
    (r"`409 (COVERED_BY_INBOUND|STALE_PROPOSAL)`", "write-back status codes"),
    (r"HTTP 409\b", "HTTP status code of the two refusals"),
    (r"for example 630 x \$2\.50 = \$1,575", "the hand-arithmetic example of CrunchCo.Tests.Cost (a fixed 630 x 2.50, not app data)"),
    (r"`shippingCost` is 0|\(25th percentile\)|take\s+3 more days|0 to 7 more days", "option model rules (Outlook.cls WHATIFDELAY, curve range; the data has no freight cost)"),
    (r"Task 1 KPI\)", "task number"),
    (r"[Ss]ection [6789]\b|\[Section [69]\]", "cross-references to sections 6 (write-back), 7 (costs), 8 (external BI) and 9 (shortage outlook)"),
]

text = open(README, encoding="utf-8").read()
if PLANT:
    text = text.replace("**$8,673**", "**$8,674**", 1)
    text = text.replace("## Sam's Monday morning", "Sam saves 42 minutes a morning.\n\n## Sam's Monday morning", 1)

flat_all = re.sub(r"\s+", " ", text)
region = text[:text.index("## Run it")]
region = re.sub(r"```.*?```", " ", region, flags=re.S)                 # code blocks: their numbers are claims above
work = re.sub(r"[ \t]+", " ", re.sub(r"[ \t]*\n[ \t]*", "\n", region))

fails = []
covered = []
for label, claim in CLAIMS:
    c = re.sub(r"\s+", " ", claim)
    if c not in flat_all:                            # the whole README, code blocks included
        fails.append("MISSING  %-22s %s" % (label, c[:200]))
        continue
    for mm in re.finditer(re.escape(c).replace("\\ ", r"\s+"), work):
        covered.append((mm.start(), mm.end()))
for nm in pname.values():                            # product names come from the data too ("Candy Canes (12 ct)")
    for mm in re.finditer(re.escape(nm), work):
        covered.append((mm.start(), mm.end()))
consts_used = {}
for rx, why in CONSTANTS:
    for mm in re.finditer(rx, work, re.M):
        covered.append((mm.start(), mm.end()))
        consts_used[why] = consts_used.get(why, 0) + 1
ignore = []
for rx in (r"`[^`\n]*`", r"\]\([^)]*\)", r"https?://\S+", r"<!--.*?-->", r"!\[[^\]]*\]"):
    for mm in re.finditer(rx, work):
        ignore.append((mm.start(), mm.end()))


def inside(spans, a, b):
    return any(s <= a and b <= e for s, e in spans)


tokens = 0
for mm in re.finditer(r"\$?\d[\d,]*(?:\.\d+)?%?", work):
    a, b = mm.start(), mm.end()
    tok = mm.group(0).rstrip(",")
    b = a + len(tok)
    prev = work[a - 1] if a else " "
    nxt = work[b] if b < len(work) else " "
    if prev.isalpha() or prev in "-_#./" or nxt.isalpha() or nxt in "-_":
        continue                                     # part of an id, a date, a file name or a version
    tokens += 1
    if inside(ignore, a, b) or inside(covered, a, b):
        continue
    line = work[max(0, work.rfind("\n", 0, a) + 1):work.find("\n", b) if work.find("\n", b) > 0 else len(work)]
    fails.append("UNCHECKED %-8s in: %s" % (tok, line.strip()[:160]))

print("claims: %d (%d found)" % (len(CLAIMS), len(CLAIMS) - sum(1 for f in fails if f.startswith("MISSING"))))
print("numbers in the checked region: %d; named constants used: %d kinds" % (tokens, len(consts_used)))
if tokens == 0:
    fails.append("no numbers found: the README region is empty or unreadable")
for f in fails:
    print("FAIL " + f)
print("README NUMBERS: %s%s" % ("PASS" if not fails else "FAIL", " (planted control)" if PLANT else ""))
sys.exit(0 if not fails else 1)
