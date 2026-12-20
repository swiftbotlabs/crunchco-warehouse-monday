"""Browser end-to-end test of the write-back path: Sam's two buttons in "Do this first", clicked in a real browser,
then SCO's state checked through SCO's own data API and our audit log, then everything put back.

usage: python tests/e2e/writeback_e2e.py [BASE] [--keep] [--out DIR]
  BASE   a running Warehouse Monday container, default http://127.0.0.1:52773 (local addresses only)
  --keep leave the closed issue and the draft PO in SCO (default: restore the state found at the start)
  --out  where to write the screenshots (default tests/e2e/out)
env:  CRUNCHCO_USER / CRUNCHCO_PASS (default superuser / SYS, the local demo account)
      PW_CHANNEL=chrome to drive an installed Google Chrome instead of Playwright's Chromium

Steps: (1) read what the dashboard proposes and the SCO state before; (2) in the browser: sign in, click
"Done: close the SCO issue", check the confirm panel, confirm; click "Draft PO", check the panel, confirm; check
the page updates; (3) through SCO's data API (/api/SC/scdata/v1): the issue is closed with Sam's note and user,
the purchase order and its line exist as a Draft; through /crunchco/api/actions/log: both writes are audited;
(4) a repeat of each request answers alreadyClosed / alreadyDrafted; (5) restore: delete the draft PO and its line,
reopen the issue, and check that the issue reads back exactly as before and the dashboard offers both buttons again.
Exit code 0 only if every check passes. No browser console errors are allowed.
"""
import base64
import json
import os
import sys
import time
import urllib.error
import urllib.parse
import urllib.request
from datetime import datetime, timezone

from playwright.sync_api import TimeoutError as PWTimeout, sync_playwright

ARGS = sys.argv[1:]
BASE = next((a for a in ARGS if a.startswith("http")), "http://127.0.0.1:52773").rstrip("/")
KEEP = "--keep" in ARGS
OUT = ARGS[ARGS.index("--out") + 1] if "--out" in ARGS else os.path.join(os.path.dirname(os.path.abspath(__file__)), "out")
USER = os.environ.get("CRUNCHCO_USER", "superuser")
PASS = os.environ.get("CRUNCHCO_PASS", "SYS")
host = urllib.parse.urlparse(BASE).hostname
if host not in ("127.0.0.1", "localhost", "::1"):
    sys.exit("refusing to write to %s: this test changes SCO data and is meant for a local demo container" % host)
AUTH = "Basic " + base64.b64encode(("%s:%s" % (USER, PASS)).encode()).decode()
SCDATA = "/api/SC/scdata/v1"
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
    """A browser wait that fails with a name instead of a stack trace."""
    try:
        fn(*a, **kw)
    except PWTimeout:
        raise Fail(msg + " (timed out)")
    ok(msg)


def http(method, path, body=None):
    data = json.dumps(body).encode() if body is not None else None
    req = urllib.request.Request(BASE + path, data=data, method=method,
                                 headers={"Authorization": AUTH, "Accept": "application/json",
                                          **({"Content-Type": "application/json"} if data is not None else {})})
    try:
        with urllib.request.urlopen(req, timeout=60) as r:
            raw = r.read(2_000_000)
            return r.status, (json.loads(raw) if raw.strip() else None)
    except urllib.error.HTTPError as e:
        raw = e.read(200_000)
        try:
            return e.code, json.loads(raw)
        except ValueError:
            return e.code, None


def issue(uid):
    st, j = http("GET", SCDATA + "/issues/" + urllib.parse.quote(uid, safe=""))
    return j if st == 200 else None


def restore(issue_before, po_uid, line_uid):
    """Put SCO back as it was: draft PO and its line deleted, the issue open again with its old fields."""
    for path in (SCDATA + "/purchaseorderlines/" + line_uid, SCDATA + "/purchaseorders/" + po_uid):
        if http("GET", path)[0] == 200:
            http("DELETE", path)
    need(http("GET", SCDATA + "/purchaseorders/" + po_uid)[0] == 404, "restore: draft PO %s deleted through SCO's data API" % po_uid)
    need(http("GET", SCDATA + "/purchaseorderlines/" + line_uid)[0] == 404, "restore: its line %s deleted" % line_uid)
    now = issue(issue_before["uid"])
    if now and now.get("status") != "open":
        patch = {k: issue_before.get(k) for k in ("status", "resolutionType", "resolutionNote", "closeTime", "resolutionUser")}
        http("PATCH", SCDATA + "/issues/" + urllib.parse.quote(issue_before["uid"], safe=""), patch)
    after = issue(issue_before["uid"]) or {}
    diff = sorted(k for k in set(issue_before) | set(after) if k != "lastUpdatedTime" and issue_before.get(k) != after.get(k))
    need(not diff, "restore: issue %s reads back as before (every field but lastUpdatedTime)%s" % (issue_before["uid"], " DIFF " + ",".join(diff) if diff else ""))


def main():
    t0 = datetime.now(timezone.utc).strftime("%Y-%m-%d %H:%M:%S")
    os.makedirs(OUT, exist_ok=True)
    print("Warehouse Monday write-back e2e against %s at %sZ" % (BASE, t0), flush=True)

    # 1. what the dashboard proposes, and SCO before
    st, m = http("GET", "/crunchco/api/monday")
    need(st == 200, "GET /crunchco/api/monday answers 200")
    close_a = next((a for a in m["actions"] if a.get("act", {}).get("kind") == "closeIssue"), None)
    need(close_a is not None, "Do this first has a close-the-issue entry (%s)" % (close_a or {}).get("title", "-"))
    draft = next((d for a in m["actions"] for d in a.get("drafts", []) if not d.get("existing") and d.get("verdict") == "short"), None)
    need(draft is not None, "Do this first offers a draft PO for a part still short after the re-check (%s)" % (draft and "%d x %s" % (draft["quantity"], draft["name"])))
    covered = next((d for a in m["actions"] for d in a.get("drafts", []) if not d.get("existing") and d.get("verdict") == "covered"), None)
    need(covered is not None and covered["quantity"] == 0, "the re-check finds a part below its minimum that the trucks due in time cover (%s)" % (covered or {}).get("name"))
    uid, note = close_a["act"]["issueId"], close_a["act"]["note"]
    before = issue(uid)
    need(before is not None and before.get("status") == "open", "SCO data API: issue %s is open before the test" % uid)
    po_uid, line_uid = draft["uid"], draft["uid"] + "-10"
    need(http("GET", SCDATA + "/purchaseorders/" + po_uid)[0] == 404, "SCO data API: purchase order %s does not exist yet" % po_uid)
    errors, failed = [], []
    try:
        with sync_playwright() as p:
            kw = {"headless": True}
            if os.environ.get("PW_CHANNEL"):
                kw["channel"] = os.environ["PW_CHANNEL"]
            browser = p.chromium.launch(**kw)
            page = browser.new_context(viewport={"width": 1440, "height": 900}, device_scale_factor=1).new_page()
            page.on("console", lambda msg: errors.append(msg.text) if msg.type == "error" else None)
            page.on("pageerror", lambda e: errors.append(str(e)))
            page.on("response", lambda r: failed.append("%d %s" % (r.status, r.url)) if r.status >= 500 else None)

            # 2a. sign in
            page.goto(BASE + "/crunchco/index.html")
            page.fill("#user", USER)
            page.fill("#pass", PASS)
            page.click("#loginForm button[type=submit]")
            waited("browser: the dashboard loaded after sign-in", page.wait_for_selector, "#actions .action", timeout=30000)
            need(page.locator("#actions > li").count() == len(m["actions"]), "browser: signed in, %d entries in Do this first" % len(m["actions"]))

            # 2b. close the SCO issue
            btn = page.locator("button[data-wb=close]", has_text=close_a["act"]["label"])
            need(btn.count() == 1, 'browser: button "%s" is there' % close_a["act"]["label"])
            btn.click()
            panel = btn.locator("xpath=ancestor::div[contains(@class,'wb')]").locator(".wb-panel")
            waited("browser: the confirm panel opened", panel.wait_for, state="visible", timeout=5000)
            need(uid in panel.locator(".wb-text").inner_text(), "browser: confirm panel names the issue %s" % uid)
            need(panel.locator("textarea").input_value() == note, "browser: the note is prefilled and editable")
            with page.expect_response(lambda r: r.url.endswith("/crunchco/api/actions/close-issue") and r.request.method == "POST") as resp:
                panel.locator("[data-ok]").click()
            r = resp.value
            body = r.json()
            need(r.status == 200 and body.get("result") == "closed", "browser: POST close-issue -> 200 closed")
            waited("browser: the panel shows a success message", page.wait_for_function, "document.querySelector('.wb-panel .wb-msg.ok') !== null", timeout=10000)
            msg = panel.locator(".wb-msg").inner_text()
            need("Closed in SCO (manual)" in msg, "browser: the panel says %r" % msg)
            waited("browser: the list reloaded without the closed issue's entry", page.wait_for_function,
                   "uid => Array.isArray(window.__actions) && window.__actions.length > 0 && !window.__actions.some(a => a.act && a.act.issueId === uid)",
                   arg=uid, timeout=15000)

            # 2c. the covered part shows "No PO needed" and no button; the server refuses a PO for it anyway
            need(page.locator(".wb .covered", has_text="No PO needed for " + covered["name"]).count() == 1, 'browser: "No PO needed for %s" is shown' % covered["name"])
            need(page.locator("button[data-wb=draft]", has_text=covered["name"]).count() == 0, "browser: no Draft PO button for %s" % covered["name"])
            st, j = http("POST", "/crunchco/api/actions/draft-po", {"item": covered["item"]})
            need(st == 409 and j["error"]["code"] == "COVERED_BY_INBOUND", "API: draft-po for %s -> 409 COVERED_BY_INBOUND" % covered["item"])
            st, j = http("POST", "/crunchco/api/actions/draft-po", {"item": draft["item"], "expectQuantity": draft["quantity"] - 10})
            need(st == 409 and j["error"]["code"] == "STALE_PROPOSAL", "API: draft-po confirmed at %d (not %d) -> 409 STALE_PROPOSAL" % (draft["quantity"] - 10, draft["quantity"]))
            need(http("GET", SCDATA + "/purchaseorders/" + covered["uid"])[0] == 404 and http("GET", SCDATA + "/purchaseorders/" + po_uid)[0] == 404,
                 "SCO data API: neither refusal wrote a purchase order")

            # 2d. draft the purchase order
            label = "Draft PO: %s × %s" % ("{:,}".format(draft["quantity"]), draft["name"])
            btn = page.locator("button[data-wb=draft]", has_text=label)
            need(btn.count() == 1, 'browser: button "%s" is there' % label)
            btn.click()
            panel = btn.locator("xpath=ancestor::div[contains(@class,'wb')]").locator(".wb-panel")
            waited("browser: the confirm panel opened", panel.wait_for, state="visible", timeout=5000)
            txt = panel.locator(".wb-text").inner_text()
            need(po_uid in txt and draft["supplier"] in txt and "draft" in txt, "browser: confirm panel names %s, %s and says draft" % (po_uid, draft["supplier"]))
            with page.expect_response(lambda r: r.url.endswith("/crunchco/api/actions/draft-po") and r.request.method == "POST") as resp:
                panel.locator("[data-ok]").click()
            r = resp.value
            body = r.json()
            need(json.loads(r.request.post_data or "{}").get("expectQuantity") == draft["quantity"], "browser: the POST carries the confirmed quantity %d" % draft["quantity"])
            need(r.status == 201 and body.get("result") == "drafted" and body["purchaseOrder"]["uid"] == po_uid, "browser: POST draft-po -> 201 drafted %s" % po_uid)
            need((body.get("recheck") or {}).get("verdict") == "short", "browser: the answer carries the server's re-check (still short)")
            waited("browser: the panel shows a success message", page.wait_for_function, "document.querySelector('.wb-panel .wb-msg.ok') !== null", timeout=10000)
            need(("Created in SCO: %s (Draft)." % po_uid) in panel.locator(".wb-msg").inner_text(), "browser: the panel says Created in SCO: %s (Draft)." % po_uid)
            waited("browser: the list reloaded and shows 'Draft PO %s is in SCO'" % po_uid,
                   page.wait_for_selector, ".wb .done:has-text('%s')" % po_uid, timeout=15000)
            page.add_style_tag(content=".top { position: static !important; }")   # no sticky header over the shot
            page.locator(".todo").screenshot(path=os.path.join(OUT, "after-writeback.png"))
            browser.close()
        need(not errors, "browser: no console errors%s" % (": " + "; ".join(errors[:3]) if errors else ""))
        need(not failed, "browser: no HTTP 5xx%s" % (": " + "; ".join(failed[:3]) if failed else ""))

        # 3. SCO's state, read through SCO's own data API, and our audit log
        now = issue(uid)
        need(now and now["status"] == "closed" and now.get("resolutionType") == "manual", "SCO data API: issue %s is closed, resolutionType manual" % uid)
        rn = now.get("resolutionNote", "")
        need(rn.startswith(note) and ("(closed by %s in warehouse monday)" % USER.lower()) in rn.lower(),
             "SCO data API: resolutionNote is Sam's note plus the user name: %r" % rn[-60:])
        st, po = http("GET", SCDATA + "/purchaseorders/" + po_uid)
        need(st == 200 and po.get("orderStatus") == "Draft" and po.get("dataSource") == "CrunchCo Warehouse Monday", "SCO data API: purchase order %s exists, status Draft" % po_uid)
        st, line = http("GET", SCDATA + "/purchaseorderlines/" + line_uid)
        need(st == 200 and int(float(line["quantity"])) == draft["quantity"] and line["productId"] == draft["item"],
             "SCO data API: line %s is %d x %s" % (line_uid, draft["quantity"], draft["item"]))
        st, lg = http("GET", "/crunchco/api/actions/log")
        mine = [e for e in lg["entries"] if e["at"][:19].replace("T", " ") >= t0 and e["user"].lower() == USER.lower()]
        c = [e for e in mine if e["action"] == "closeIssue" and e["target"] == uid and e["outcome"] == "done" and e["httpStatus"] == 200 and "-> closed" in e["detail"]]
        d = [e for e in mine if e["action"] == "draftPurchaseOrder" and e["target"] == draft["item"] and e["outcome"] == "done" and e["httpStatus"] == 201 and e["detail"].startswith(po_uid)]
        need(len(c) == 1 and len(d) == 1, "audit log: one closeIssue (200, '-> closed') and one draftPurchaseOrder (201, %s) by %s since the start" % (po_uid, USER))
        st, m2 = http("GET", "/crunchco/api/monday")
        ex = next((d2.get("existing") for a in m2["actions"] for d2 in a.get("drafts", []) if d2["item"] == draft["item"]), None)
        need(ex and ex["uid"] == po_uid and ex["quantity"] == draft["quantity"], "dashboard API: the stock entry now lists draft %s" % po_uid)

        # 4. a repeat changes nothing
        st, j = http("POST", "/crunchco/api/actions/close-issue", {"issueId": uid, "note": "second click"})
        need(st == 200 and j["result"] == "alreadyClosed" and issue(uid)["resolutionNote"] == now["resolutionNote"], "repeat close-issue -> 200 alreadyClosed, note unchanged")
        st, j = http("POST", "/crunchco/api/actions/draft-po", {"item": draft["item"]})
        need(st == 200 and j["result"] == "alreadyDrafted", "repeat draft-po -> 200 alreadyDrafted")
    finally:
        if not KEEP:
            restore(before, po_uid, line_uid)
    if not KEEP:
        st, m3 = http("GET", "/crunchco/api/monday")
        need(any(a.get("act", {}).get("issueId") == uid for a in m3["actions"]) and
             any(d3["uid"] == po_uid and not d3.get("existing") for a in m3["actions"] for d3 in a.get("drafts", [])),
             "restore: the dashboard offers both buttons again")
    print("E2E PASSED: %d checks" % checks, flush=True)


if __name__ == "__main__":
    try:
        main()
    except (Fail, PWTimeout) as e:
        print("FAIL " + str(e).splitlines()[0], flush=True)
        print("E2E FAILED after %d checks" % checks, flush=True)
        sys.exit(1)
