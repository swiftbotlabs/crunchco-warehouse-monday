"""Offline checks of demo/snapshot.py (no gate, no container): every API value is escaped, odd data never breaks the
page, and a sample render carries the numbers. Positive controls: with esc() stubbed to the identity the escaping check
must fail, and a planted javascript: link must not survive.

usage: python3 -I demo/tests/snapshot_test.py [web/index.html]
"""
import html.parser
import json
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.append(os.path.dirname(HERE))
import snapshot  # noqa: E402

TPL = open(sys.argv[1] if len(sys.argv) > 1 else os.path.join(HERE, "..", "..", "web", "index.html"), encoding="utf-8").read()
PAY = "\"'><x-evil onmouseover=1 x=`>"
fails = []


def expect(name, ok):
    print(("PASS " if ok else "FAIL ") + name)
    if not ok:
        fails.append(name)


def poison(v):
    if isinstance(v, dict):
        return {k: poison(x) for k, x in v.items()}
    if isinstance(v, list):
        return [poison(x) for x in v]
    if isinstance(v, str):
        return PAY
    return v


class Scan(html.parser.HTMLParser):
    def __init__(self):
        super().__init__()
        self.bad = []

    def handle_starttag(self, tag, attrs):
        if tag == "x-evil":
            self.bad.append(tag)
        for k, v in attrs:
            if k.startswith("on") or (k == "href" and (v or "").strip().lower().startswith("javascript:")):
                self.bad.append(f"{tag}[{k}]")


SAMPLE = {
    "asOfLabel": "Fri 11 Dec 2026", "shipCutoff": "2027-01-01", "minShelfLifeDays": 21,
    "kpis": [{"name": "SupplierOnTimeDelivery", "value": 60, "status": "red", "details": {"rawValue": 994, "baseValue": 1667}},
             {"name": "LateSalesOrders", "value": 157, "status": "red"}],
    "lateOrders": {"overdueCount": 93, "inTransitLateCount": 64, "byStatus": [{"label": "Late - not shipped", "value": 93}],
                   "overdue": [{"order": "425dc658-712e", "store": "Hearthside Gifts", "status": "PartialShip", "committedShip": "2026-12-04",
                                "committedDelivery": "2026-12-17", "daysOverdue": 7, "value": 54.99}], "overdueValue": 8673},
    "actions": [{"rank": 1, "severity": 3, "area": "orders", "title": "Ship 93 overdue store orders ($8,673)", "detail": "d", "link": "javascript:alert(1)",
                 "cost": {"units": 173, "unitLabel": "baskets", "usd": 8673, "usdLabel": "store order value", "deadline": "2026-12-11", "today": True,
                          "deadlineLabel": "x", "math": ["a"]}, "act": {"kind": "closeIssue", "label": "Done"}, "drafts": [{"quantity": 0, "name": "Candy Canes", "verdict": "covered", "recheck": {"summary": "Re-checked live: no PO needed"}},
                                                                     {"quantity": 360, "name": "Dark Chocolate Santas", "verdict": "short", "recheck": {"summary": "still short by 358"}}]}],
    "suppliers": [{"supplier": "Golden Oven Bakery", "delivered": 292, "keptPct1": 56.5, "needPct1": 63.7}],
    "supplierWeeks": [{"week": "2026W48", "keptPct": 70, "needPct": 84, "delivered": 648}],
    "humidity": {"mode": "demo", "fetchedAt": "2026-12-11T07:00", "threshold": 65, "severe": 80, "dockTempC": 13,
                 "hours": [{"t": "2026-12-12 10:00", "dockRH": 77, "forecast": 1}], "openIssues": [{"severity": 2, "description": "Damp air"}]},
    "inventory": {"totals": {"expired": 5091, "tooSoon": 61189, "expiredValue": 24601, "tooSoonValue": 317034},
                  "items": [{"item": "PART003", "name": "Gingerbread Cookies", "shippable": 303, "minStock": 580, "belowMin": 1, "valueAtRisk": "1845"}]},
    "revenue": [{"label": "Chocolate Deluxe Basket", "value": 53091.15}],
    "integration": {"errors": 0, "warnings": 0, "messages": {"total": 9, "errors": 0}, "groups": []},
    "lateTrucks": {"pastNeedDate": 27, "pastPromise": 23, "both": 19, "needOnly": 8, "promiseOnly": 4},
}
OUTLOOK = {"summary": {"ordersWaiting": 362, "baskets": 782, "value": 40342, "stores": 10, "skus": 3, "inTransitTrucks": 110, "overdueTrucks": 48,
                       "overdueTrucksForShortParts": 13, "firstShortDate": "2026-12-09"},
           "skus": [{"name": "Candy Canes", "onHand": 70, "openOrderDemand": 676, "ordersWaiting": 280, "firstShortDate": "2026-12-09",
                     "inboundTrucks": [{"units": 280, "late": 1, "status": "past its ETA (Dec 8)"}],
                     "options": {"shortfallUnits": 606, "whatIfDelayDays": 3, "recommended": "wait", "lateSupplier": "Harvest Hollow Nut Co.",
                                 "why": "No other option keeps more orders on time",
                                 "list": [{"kind": "wait", "label": "Wait for the trucks on the road", "arrives": "", "arrivesNote": "late trucks", "extraSpendUsd": 0,
                                           "spendNote": "nothing extra", "savable": 265, "onTimeBestCase": 256, "onTimeIfLate": 226, "lateValueIfLate": 4754, "breakEvenDelayDays": ""},
                                          {"kind": "rush", "label": "Ask Harvest Hollow Nut Co. to rush 610 more", "arrives": "2026-12-15", "arrivesNote": "fastest quarter",
                                           "extraSpendUsd": 1525, "spendNote": "610 x $2.50", "savable": 265, "onTimeBestCase": 256, "onTimeIfLate": 226,
                                           "lateValueIfLate": 4754, "breakEvenDelayDays": 4}],
                                 "curve": [{"delayDays": 0, "wait": 256, "rush": 256}, {"delayDays": 4, "wait": 221, "rush": 226}]}}],
           "orders": [{"store": "EVERGREEN GROCERS", "committedShip": "2026-12-09", "overdue": 1, "baskets": 2, "value": 99.98,
                       "shortParts": [{"name": "Candy Canes", "truckStatus": "past its ETA (Dec 8)"}]}]}
LOT = (200, {"lot": {"lotId": "111f92ef", "quantity": 2960, "uom": "Each", "expirationDate": "2027-01-11", "daysToExpiry": 31},
             "skipped": {"expired": {"lots": 0}, "tooSoon": {"lots": 5, "quantity": 100}}, "shipCutoff": "2027-01-01", "nextLots": []})

# 1. a normal render carries the numbers and no sign-in form
page, misses = snapshot.render_page(TPL, SAMPLE, OUTLOOK, LOT)
expect("sample: nothing missing", misses == [])
expect("sample: KPI 59.6", ">59.6<" in page)
expect("sample: outlook 362", "<strong>362</strong>" in page)
expect("sample: no sign-in form", "Sign in to Warehouse Monday" not in page and 'type="password"' not in page)
expect("sample: no Loading line", "Loading the warehouse" not in page)
expect("sample: javascript: link dropped", "javascript:" not in page)
expect("sample: options rendered with the recommendation", 'Do: Wait for the trucks on the road' in page and "4+ days" in page and '<h3 class="subh" id="outOptH">' in page)
expect("sample: covered draft says no PO, short draft keeps its (disabled) button", "No PO needed for Candy Canes" in page and "Draft PO: 360 &times; Dark Chocolate Santas" in page)

# 2. every string attacker-shaped: no tag or on* attribute gets through
for name, m, o, lot in (("monday", poison(SAMPLE), OUTLOOK, LOT), ("outlook", SAMPLE, poison(OUTLOOK), LOT),
                        ("lot", SAMPLE, OUTLOOK, (200, poison(LOT[1]))), ("lot error", SAMPLE, OUTLOOK, (404, {"error": {"code": PAY, "message": PAY}}))):
    p, _ = snapshot.render_page(TPL, m, o, lot)
    sc = Scan(); sc.feed(p)
    expect(f"escaped: {name}", sc.bad == [])

# 3. positive control: without escaping the same check must catch the payload
real = snapshot.esc
snapshot.esc = lambda v: "" if v is None else str(v)
p, _ = snapshot.render_page(TPL, poison(SAMPLE), OUTLOOK, LOT)
sc = Scan(); sc.feed(p)
snapshot.esc = real
expect("control: identity esc is caught", bool(sc.bad))

# 4. odd data (wrong types, missing keys, zero bases) never raises and never brings back the sign-in form
ODD = [{}, {"kpis": [{"name": "SupplierOnTimeDelivery", "value": 1, "details": {"rawValue": "x", "baseValue": "y"}}]},
       {"kpis": [{"name": "ExpiringInventoryPct", "value": 1, "details": {}}]}, {"humidity": "nope", "inventory": {"items": "nope"}},
       {"actions": [{"cost": {"deadline": "not-a-date", "units": None}}]}, json.loads(json.dumps(SAMPLE).replace("2026-12", "zzzz-zz"))]
for i, m in enumerate(ODD):
    try:
        p, miss = snapshot.render_page(TPL, m, {"summary": {"ordersWaiting": 1}, "skus": "x"}, (500, None))
        expect(f"odd data {i}: renders, no sign-in", "Sign in to Warehouse Monday" not in p and '<main id="app">' in p)
    except Exception as e:  # noqa: BLE001
        expect(f"odd data {i}: raised {type(e).__name__}", False)

print("FAILS:", fails)
sys.exit(1 if fails else 0)
