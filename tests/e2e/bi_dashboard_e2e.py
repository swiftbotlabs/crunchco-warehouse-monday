"""Browser end-to-end test of the external BI report: Apache Superset's "Sam's supplier calls" dashboard, read
through the read-only IRIS login, checked against what the Warehouse Monday app itself computes.

usage: python tests/e2e/bi_dashboard_e2e.py [SUPERSET] [--app BASE] [--out DIR]
  SUPERSET  the BI service, default http://127.0.0.1:8088 (local addresses only)
  --app     the Warehouse Monday container, default http://127.0.0.1:52773
  --out     where to write the screenshots (default tests/e2e/out)
env:  BI_ADMIN_PASSWORD (default admin), CRUNCHCO_USER / CRUNCHCO_PASS (default superuser / SYS)
      PW_CHANNEL=chrome to drive an installed Google Chrome instead of Playwright's Chromium

The expected numbers come from /crunchco/api/monday (ObjectScript in CrunchCo.API.Monday), not from the SQL
views the dashboard reads, so a wrong view, metric or chart setting fails here.
Steps: (1) sign in, open the dashboard, every chart renders without an error; (2) the three big numbers equal the
app's supplier KPIs; (3) "Whom to call" lists every supplier in the app's order: the "Call now" suppliers in the
order of the app's actions with their units and dollars, then the "Ask" group with the app's totals, and each
row's late trucks, kept % and need % equal the app's; (4) the late-deliveries table holds only late rows;
(5) pick one supplier in the filter bar, as Sam would: the big numbers change to that supplier's, every late row
is that supplier's, and "Whom to call" still ranks all six. Exit code 0 only if every check passes.
"""
import base64
import json
import os
import re
import sys
import time
import urllib.parse
import urllib.request

from playwright.sync_api import TimeoutError as PWTimeout, sync_playwright

ARGS = sys.argv[1:]
BI = next((a for a in ARGS if a.startswith("http") and (ARGS.index(a) == 0 or ARGS[ARGS.index(a) - 1] != "--app")),
          "http://127.0.0.1:8088").rstrip("/")
APP = (ARGS[ARGS.index("--app") + 1] if "--app" in ARGS else "http://127.0.0.1:52773").rstrip("/")
OUT = ARGS[ARGS.index("--out") + 1] if "--out" in ARGS else os.path.join(os.path.dirname(os.path.abspath(__file__)), "out")
for u in (BI, APP):
    if urllib.parse.urlparse(u).hostname not in ("127.0.0.1", "localhost", "::1"):
        sys.exit("refusing %s: this test is meant for a local demo" % u)
ADMIN_PW = os.environ.get("BI_ADMIN_PASSWORD", "admin")
AUTH = "Basic " + base64.b64encode(("%s:%s" % (os.environ.get("CRUNCHCO_USER", "superuser"),
                                               os.environ.get("CRUNCHCO_PASS", "SYS"))).encode()).decode()
DASH = BI + "/superset/dashboard/supplier-calls/?standalone=1"
PICK = "Golden Oven Bakery"
checks = 0


def ok(msg):
    global checks
    checks += 1
    print("ok   " + msg, flush=True)


class Fail(Exception):
    pass


def need(cond, msg):
    if not cond:
        raise Fail(msg)
    ok(msg)


def waited(msg, fn, *a, **kw):
    try:
        fn(*a, **kw)
    except PWTimeout:
        raise Fail(msg + " (timed out)")
    ok(msg)


def num(text):
    t = text.strip().replace(",", "").replace("$", "").replace("%", "")
    return float(t) if re.fullmatch(r"-?\d+(\.\d+)?", t) else None


def app_expected():
    req = urllib.request.Request(APP + "/crunchco/api/monday", headers={"Authorization": AUTH, "Accept": "application/json"})
    with urllib.request.urlopen(req, timeout=120) as r:
        d = json.loads(r.read(5_000_000))
    sup = {s["supplier"]: s for s in d["suppliers"]}
    warn = {k["name"]: k["warning"] for k in d["kpis"]}
    calls = [a for a in d["actions"] if a["area"] == "suppliers" and a["title"].startswith("Call ")]
    asks = [a for a in d["actions"] if a["area"] == "suppliers" and a["title"].startswith("Ask ")]
    return sup, warn, calls, asks


def table(holder):
    heads = [h.inner_text().strip() for h in holder.locator("thead th").all()]
    rows = [[c.inner_text().strip() for c in r.locator("td").all()] for r in holder.locator("tbody tr").all()]
    return heads, [r for r in rows if len(r) == len(heads)]


def col(heads, word):
    norm = [h.lower().replace("\n", " ") for h in heads]
    hits = [i for i, h in enumerate(norm) if h == word.lower()] or [i for i, h in enumerate(norm) if word.lower() in h]
    if len(hits) != 1:
        raise Fail("table header %r: %d columns match in %s" % (word, len(hits), heads))
    return hits[0]


def wait_charts(page, what):
    waited(what + ": every chart finished loading",
           page.wait_for_function, "() => document.querySelectorAll('.dashboard-component-chart-holder').length >= 7 && "
           "document.querySelectorAll('.dashboard-component-chart-holder .loading, [data-test=\"loading-indicator\"]').length === 0",
           timeout=120000)
    page.wait_for_timeout(1500)
    errs = page.locator(".dashboard-component-chart-holder [role=alert], .dashboard-component-chart-holder .alert")
    need(errs.count() == 0, what + ": no chart shows an error" + ("" if errs.count() == 0 else ": " + errs.first.inner_text()[:200]))


def shoot(page, name):
    page.evaluate("() => { window.scrollTo(0, 0); document.querySelectorAll('*').forEach(e => { if (e.scrollTop) e.scrollTop = 0; }); }")
    page.wait_for_timeout(800)
    page.screenshot(path=os.path.join(OUT, name), full_page=True)


def big_numbers(page):
    return [t.strip() for t in page.locator(".header-line").all_inner_texts()]


def main():
    os.makedirs(OUT, exist_ok=True)
    print("Warehouse Monday BI e2e: Superset %s, app %s at %s" % (BI, APP, time.strftime("%Y-%m-%d %H:%M:%SZ", time.gmtime())), flush=True)
    sup, warn, calls, asks = app_expected()
    need(len(sup) == 6 and len(calls) >= 1 and len(asks) == 1,
         "app: %d suppliers, %d 'Call' actions, %d 'Ask' action (/crunchco/api/monday)" % (len(sup), len(calls), len(asks)))
    kept = sum(s["kept"] for s in sup.values()); met = sum(s["needMet"] for s in sup.values())
    deliv = sum(s["delivered"] for s in sup.values()); road = sum(s["willMissPromise"] for s in sup.values())
    want_all = ["%.1f%%" % (100.0 * kept / deliv), "%.1f%%" % (100.0 * met / deliv), str(road)]
    p = sup[PICK]
    want_pick = ["%.1f%%" % (100.0 * p["kept"] / p["delivered"]), "%.1f%%" % (100.0 * p["needMet"] / p["delivered"]), str(p["willMissPromise"])]

    errors = []
    with sync_playwright() as pw:
        browser = pw.chromium.launch(headless=True, channel=os.environ.get("PW_CHANNEL") or None)
        page = browser.new_context(viewport={"width": 1600, "height": 1000}).new_page()
        page.on("pageerror", lambda e: errors.append(str(e)[:300]))
        page.goto(BI + "/login/")
        waited("Superset login page", page.wait_for_selector, "#username", timeout=60000)
        page.fill("#username", "admin"); page.fill("#password", ADMIN_PW)
        page.click("[data-test=login-button]")
        waited("signed in to Superset", page.wait_for_url, lambda u: "/login" not in u, timeout=60000)
        page.goto(DASH)
        wait_charts(page, "dashboard")

        nums = big_numbers(page)
        need(nums == want_all, "big numbers %s equal the app's KPIs %s (kept, met need, late trucks)" % (nums, want_all))

        whom = page.locator(".dashboard-component-chart-holder").filter(has=page.locator("th", has_text="What to do"))
        need(whom.count() == 1, "'Whom to call' table found")
        heads, rows = table(whom)
        need(len(rows) == 6, "'Whom to call' lists %d suppliers" % len(rows))
        ci = {k: col(heads, k) for k in ("#", "Supplier", "What to do", "Late trucks", "Units", "$ on", "Kept", "Met our need", "Deliveries")}
        need([r[ci["#"]] for r in rows] == [str(i) for i in range(1, 7)], "ranks read 1 to 6 from the top")
        names = [r[ci["Supplier"]] for r in rows]
        n_call = len(calls)
        need(names[:n_call] == [a["title"][5:].split(":")[0] for a in calls],
             "the first %d rows are the app's 'Call' actions in the app's order: %s" % (n_call, names[:n_call]))
        for a, r in zip(calls, rows):
            need(r[ci["What to do"]] == "Call now" and num(r[ci["Units"]]) == a["cost"]["units"] and num(r[ci["$ on"]]) == a["cost"]["usd"],
                 "%s: Call now, %s units, %s, as the app's action" % (r[ci["Supplier"]], r[ci["Units"]], r[ci["$ on"]]))
        rest = rows[n_call:]
        units = sum(num(r[ci["Units"]]) for r in rest); usd = sum(num(r[ci["$ on"]]) for r in rest)
        a = asks[0]
        need(all(r[ci["What to do"]].startswith("Ask") for r in rest) and ("Ask %d suppliers" % len(rest)) in a["title"]
             and units == a["cost"]["units"] and abs(usd - a["cost"]["usd"]) <= len(rest),
             "the other %d rows are the app's 'Ask' group: %d units (app %d), $%d (app $%d; each row rounded)"
             % (len(rest), units, a["cost"]["units"], usd, a["cost"]["usd"]))
        for r in rows:
            s = sup[r[ci["Supplier"]]]
            need((num(r[ci["Late trucks"]]), num(r[ci["Kept"]]), num(r[ci["Met our need"]]), num(r[ci["Deliveries"]]))
                 == (s["willMissPromise"], s["keptPct1"], s["needPct1"], s["delivered"]),
                 "%s: %s late trucks, kept %s%%, need %s%%, %s deliveries, as the app" % (
                     r[ci["Supplier"]], r[ci["Late trucks"]], r[ci["Kept"]], r[ci["Met our need"]], r[ci["Deliveries"]]))
            call = s["keptPct1"] < warn["SupplierOnTimeDelivery"] and s["needPct1"] < warn["SupplierNeedDateMet"]
            need((r[ci["What to do"]] == "Call now") == call, "%s: '%s' follows the call rule (Call now when both KPIs are below the SCO warning)" % (
                r[ci["Supplier"]], r[ci["What to do"]]))

        late = page.locator(".dashboard-component-chart-holder").filter(has=page.locator("input[placeholder*='records']"))
        need(late.count() == 1, "'Late deliveries' table found")
        count_all = int(re.search(r"(\d[\d,]*)", late.locator("input[placeholder*='records']").get_attribute("placeholder")).group(1).replace(",", ""))
        lh, lrows = table(late)
        dp, dn = col(lh, "vs promise"), col(lh, "vs need")
        need(count_all > 0 and lrows and all((num(r[dp]) or 0) > 0 or (num(r[dn]) or 0) > 0 for r in lrows),
             "'Late deliveries': %d records, every row on the first page is late vs promise or need" % count_all)
        shoot(page, "bi-dashboard.png")
        whom.screenshot(path=os.path.join(OUT, "bi-whom-to-call.png"))

        page.click('[data-test="NATIVE_FILTER-supplier"]')
        opt = page.locator(".ant-select-item-option[title='%s']" % PICK)
        waited("filter bar: the Supplier list offers %s" % PICK, opt.wait_for, timeout=30000)
        opt.click()
        page.keyboard.press("Escape")
        page.click('[data-test="filter-bar__apply-button"]')
        waited("after picking %s, the big numbers change to %s" % (PICK, want_pick), page.wait_for_function,
               "w => JSON.stringify([...document.querySelectorAll('.header-line')].map(e => e.innerText.trim())) === JSON.stringify(w)",
               arg=want_pick, timeout=120000)
        wait_charts(page, "filtered dashboard")
        lph = page.locator(".dashboard-component-chart-holder").filter(has=page.locator("input[placeholder*='records']"))
        count_pick = int(re.search(r"(\d[\d,]*)", lph.locator("input[placeholder*='records']").get_attribute("placeholder")).group(1).replace(",", ""))
        lh, lrows = table(lph)
        si = col(lh, "Supplier")
        need(0 < count_pick < count_all and lrows and all(r[si] == PICK for r in lrows),
             "'Late deliveries' now %d records (was %d), every row is %s" % (count_pick, count_all, PICK))
        heads, rows = table(whom)
        need(len(rows) == 6 and rows[0][col(heads, "Supplier")] == names[0], "'Whom to call' still ranks all six (the filter leaves it whole)")
        shoot(page, "bi-supplier-picked.png")
        browser.close()
    need(not errors, "no page errors in the browser" + ("" if not errors else ": " + errors[0]))


if __name__ == "__main__":
    try:
        main()
    except (Fail, PWTimeout) as e:
        print("FAIL " + str(e).splitlines()[0][:400], flush=True)
        print("BI E2E FAILED after %d checks" % checks, flush=True)
        sys.exit(1)
    print("BI E2E PASSED: %d checks" % checks, flush=True)
