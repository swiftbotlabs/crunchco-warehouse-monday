"""Open the dashboard through the gate the way the Worker does (gate key header) and check it renders signed in."""
import os, sys, json
from playwright.sync_api import sync_playwright
G = os.environ.get("GATE", "http://127.0.0.1:8952")
KEY = os.environ["WM_GATE_KEY"]
errs, csp = [], []
with sync_playwright() as p:
    b = p.chromium.launch(channel="chrome")
    for vw in ({"width": 1366, "height": 900}, {"width": 390, "height": 844}):
        ctx = b.new_context(viewport=vw, extra_http_headers={"X-WM-Gate": KEY})
        pg = ctx.new_page()
        pg.on("console", lambda m: errs.append(m.text) if m.type == "error" else None)
        pg.on("pageerror", lambda e: errs.append(str(e)))
        pg.goto(G + "/", wait_until="networkidle")
        pg.wait_for_timeout(2500)
        login_visible = pg.is_visible("#login")
        app_visible = pg.is_visible("#app")
        kpis = pg.locator("#kpis > *").count()
        actions = pg.locator("#actions li").count()
        banner = pg.locator("div[role=note]").first.inner_text()[:60]
        logout_hidden = not pg.is_visible("#logout")
        pg.screenshot(path=f"/data/intersystems/demo/tests/shot-{vw['width']}.png", full_page=False)
        print(json.dumps({"vw": vw["width"], "login_visible": login_visible, "app_visible": app_visible, "kpis": kpis,
                          "actions": actions, "logout_hidden": logout_hidden, "banner": banner}))
        ctx.close()
    b.close()
print("console errors:", errs[:5])
ok = not errs
sys.exit(0 if ok else 1)
