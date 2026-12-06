"""Take dashboard screenshots with Playwright (deviceScaleFactor 1).

usage: python tests/screenshots.py [base_url] [out_dir]
env:   CRUNCHCO_USER / CRUNCHCO_PASS (default superuser / SYS, the local demo account)
       PW_CHANNEL=chrome to use an installed Google Chrome instead of Playwright's Chromium
"""
import os
import sys
from playwright.sync_api import sync_playwright

base = sys.argv[1] if len(sys.argv) > 1 else "http://localhost:52773"
out = sys.argv[2] if len(sys.argv) > 2 else "docs/screenshots"
user = os.environ.get("CRUNCHCO_USER", "superuser")
pw = os.environ.get("CRUNCHCO_PASS", "SYS")
os.makedirs(out, exist_ok=True)

with sync_playwright() as p:
    kw = {"headless": True}
    if os.environ.get("PW_CHANNEL"):
        kw["channel"] = os.environ["PW_CHANNEL"]
    browser = p.chromium.launch(**kw)
    errors = []
    for name, vp in (("dashboard-desktop", {"width": 1440, "height": 900}), ("dashboard-mobile", {"width": 390, "height": 844})):
        ctx = browser.new_context(viewport=vp, device_scale_factor=1)
        page = ctx.new_page()
        page.on("console", lambda m: errors.append(m.text) if m.type == "error" else None)
        page.on("pageerror", lambda e: errors.append(str(e)))
        page.goto(base + "/crunchco/index.html")
        page.fill("#user", user)
        page.fill("#pass", pw)
        page.click("#loginForm button[type=submit]")
        page.wait_for_selector("#actions li", timeout=30000)
        page.wait_for_selector(".lotcard", timeout=30000)
        page.wait_for_timeout(500)
        page.screenshot(path=os.path.join(out, name + ".png"), full_page=True)
        if name == "dashboard-desktop":
            page.screenshot(path=os.path.join(out, "dashboard-first-screen.png"), full_page=False)
            n = page.locator("#actions li").count()
            k = page.locator(".kpi").count()
            print("actions:", n, "kpi tiles:", k)
            if n < 1 or k < 5:
                errors.append("dashboard incomplete: %d actions, %d kpi tiles" % (n, k))
        ctx.close()
    # IRIS BI dashboard (Zen); log in through the portal login form
    ctx = browser.new_context(viewport={"width": 1440, "height": 900}, device_scale_factor=1)
    page = ctx.new_page()
    page.goto(base + "/csp/sc/_DeepSee.UserPortal.DashboardViewer.zen?DASHBOARD=CrunchCo/Monday%20Morning.dashboard")
    if page.locator("input[name=IRISUsername]").count():
        page.fill("input[name=IRISUsername]", user)
        page.fill("input[name=IRISPassword]", pw)
        page.click("input[type=submit], button[type=submit]")
    page.wait_for_timeout(8000)
    page.screenshot(path=os.path.join(out, "iris-bi-dashboard.png"), full_page=False)
    ctx.close()
    browser.close()
    if errors:
        print("BROWSER ERRORS:", errors)
        sys.exit(1)
    print("screenshots written to", out)
