# Warehouse Monday: the full write-up

The [README](README.md) is the short version. This is everything behind it: how each part works, the review
questions, what a reader might ask next (with the evidence), the tests and the bugs. Every number from the top of this
document down to "Run it" is re-derived from the running app by `tests/readme_numbers.py --readme DETAILS.md`.

## Overview

**TL;DR.** Four items at CrunchCo are below minimum stock, but only one of them needs a purchase order: the trucks due in
time already cover the other three. Warehouse Monday is one screen on InterSystems Supply Chain Orchestrator (SCO) that
tells Sam, the warehouse manager, what to do first on a Monday morning in December, and what waiting costs. Before it
writes a purchase order into SCO, the server counts the shelf, the open store orders and the trucks again, and refuses an
order that is not needed (HTTP 409, nothing written). The one order still needed, and the damp-air issue Sam closes, are
written through SCO's own APIs. It covers all four contest tasks. The screen runs on the contest's own date
(today is **Friday 11 December 2026** in the contest data; the demo clock is 07:00 that morning).

**What the screen tells Sam this morning**

1. **Ship 93 overdue store orders ($8,673).** They missed the ship date we committed to; the lot API says which lot to pack for each.
2. **Damp air at the docks Sat Dec 12 10:00 to Sun Dec 13 10:00 (est. 77% RH).** Keep the dock doors shut and move cookies and candy canes away from them; the alert is an SCO Issue that Sam closes with one click and a note.
3. **No purchase order for Candy Canes (12 ct).** It is below its minimum, but the trucks due by Dec 21 cover the open orders: 70 + 1,368 - 676 = 762 against a minimum of 700. An order placed anyway gets HTTP 409 COVERED_BY_INBOUND and nothing is written.
4. **Draft one purchase order: 360 x Dark Chocolate Santas** from Cocoa Ridge Chocolatiers, written into SCO and read back through SCO's own API. The open Santas orders still ship on time if the late trucks come (the outlook says wait); the draft keeps the shelf at its minimum if they don't ([why both](#three-pairs-of-numbers-that-look-like-they-disagree)).
5. **Chase Harvest Hollow Nut Co. instead of paying for a rush.** 362 open store orders can't ship from the shelf until trucks arrive; for Candy Canes (12 ct), waiting keeps as many orders on time as reordering or rushing unless the late trucks slip 4 more days.
6. **Call Golden Oven Bakery and Prairie Crunch Snacks:** they miss both their own promises and the dates we asked for (56.5% / 63.7% and 57.3% / 59.6%).

![Warehouse Monday, first screen](docs/screenshots/dashboard-first-screen.png)

**Try it live, no sign-in:** https://warehouse-monday.swiftbotlab.workers.dev (shared sandbox, data resets every 6 hours)

**Demo video:** <!--VIDEO_TLDR-->[Sam's Monday morning, 4:38](https://youtu.be/6pKJ4oFXNQc)<!--/VIDEO_TLDR--> · **On Open Exchange:** [Warehouse Monday](https://openexchange.intersystems.com/package/Warehouse-Monday-2)

```bash
git clone https://github.com/swiftbotlabs/crunchco-warehouse-monday.git warehouse-monday && cd warehouse-monday
docker compose up -d --build        # 4 min 31 s on a clean machine (measured, below): SCO + data + cubes + KPIs + issues
open http://localhost:52773/crunchco/index.html      # sign in: superuser / SYS (local demo only)
./scripts/poc.sh                    # decide, re-check, refuse a covered PO, write one, read it back from SCO
```

**Already running SCO?** Install it from the community package registry (IPM, version 1.0.3) in the SC namespace:
`zpm "install crunchco-warehouse-monday"` ([full steps for a fresh SCO](#ipm-into-an-existing-sco-instance)).

## Why this beats a threshold dashboard

A threshold dashboard sees four items below their minimum and says reorder all four. Warehouse Monday first counts the
trucks due in time and the stock already owed to open store orders, and the server enforces that check, so the app
does not write a purchase order that the trucks still due in time already cover:

- **It refuses a purchase order the trucks already cover.** Three of the four items below their minimum need nothing. A
  PO for Candy Canes anyway gets `409 COVERED_BY_INBOUND` and nothing is written.
- **It refuses a stale one.** If stock or trucks changed since Sam looked, a confirmed quantity that no longer matches
  gets `409 STALE_PROPOSAL` with the fresh quantity, and nothing is written.
- **It writes the one order that is still needed into SCO** (Dark Chocolate Santas) through SCO's own purchase order
  API, and reads it back from SCO.
- **For each short SKU it weighs waiting against buying:** wait, reorder from another supplier, or ask the late supplier
  to rush, each with its date, its cost, the orders it keeps on time, and how late the trucks must get before it beats
  waiting ([section 9](#options-wait-reorder-or-rush)).
- **Every entry says what waiting costs**, in units, dollars from the dataset's own price fields and a deadline, with the
  arithmetic one click away.

![The re-check before a draft PO](docs/screenshots/stock-recheck.png)

**Check it yourself: one call each, no install, no sign-in.** Both go to the live demo and write nothing (on the shared
demo, once a visitor has drafted the Santas order, the second call answers `alreadyDrafted` instead of HTTP 409):

```bash
curl -s -X POST -H 'Content-Type: application/json' -d '{"item":"PART001"}' https://warehouse-monday.swiftbotlab.workers.dev/crunchco/api/actions/draft-po
# HTTP 409 {"error":{"code":"COVERED_BY_INBOUND","message":"Re-checked live: 70 on the shelf + 1,368 on trucks due by Dec 21
#   - 676 owed to open orders = 762 by Dec 21 (1,842 if the 1,080 on trucks past their ETA come too), not below the minimum
#   of 700: no PO needed unless those trucks slip. Nothing was written.", ...}}
curl -s -X POST -H 'Content-Type: application/json' -d '{"item":"PART008","expectQuantity":350}' https://warehouse-monday.swiftbotlab.workers.dev/crunchco/api/actions/draft-po
# HTTP 409 {"error":{"code":"STALE_PROPOSAL","message":"Stock or trucks changed since you looked: the order is now 360,
#   not 350. Nothing was written; confirm the new quantity.", ...}}
```

On your own copy, `./scripts/poc.sh` runs the whole loop (decide, both refusals, write the purchase order into SCO, read
it back, close the humidity issue) and exits non-zero if any step fails ([expected output](#one-command-poc)). The unit
tests behind it: `CrunchCo.Tests.WriteBack:TestRecheckCovered` and `CrunchCo.Tests.Outlook:TestOptions`.

![Options for Candy Canes: wait, reorder or rush](docs/screenshots/outlook-options.png)

## Three pairs of numbers that look like they disagree

The screen answers different questions in different panels. Where two answers seem to clash, this is what each one asks.

**`4 items below minimum stock`, but one purchase order.** "Below minimum" is the static reorder line (the shelf against
the item's minimum). Before it writes, the re-check adds the trucks due by the day a new order would arrive and takes off
what open store orders still need:

| Item | Shelf | + trucks due by Dec 21 | - open orders | = projected | Minimum | Result |
|---|---|---|---|---|---|---|
| Candy Canes (12 ct) | 70 | 1,368 | 676 | 762 | 700 | covered: no PO |
| Gingerbread Cookies (10 ct) | 303 | 1,261 | 652 | 912 | 580 | covered: no PO |
| Gingerbread House Kit | 480 | 1,892 | 254 | 2,118 | 950 | covered: no PO |
| Dark Chocolate Santas | 380 | 770 | 888 | 262 | 620 | short by 358: **Draft PO 360** |

So three are covered and only Dark Chocolate Santas gets a draft. The same entry says *check receiving first* because all
four items have trucks already past their ETA: if those trucks came in but were not booked as received, the shelf is low
on paper only, and that is cheaper to find out than any purchase order.

**Dark Chocolate Santas: "Draft PO" in Do this first, "Wait" in the shortage outlook.** Two questions, two answers. The
outlook asks *will the open Santas orders ship on time?* It counts the trucks already past their ETA as coming (tomorrow,
or some days late), and with them every waiting Santas order ships on time in every option, so buying more changes
nothing for those orders: wait. The re-check asks *will the shelf still be at its minimum after those orders?* It leaves
out the trucks already past their ETA, and without them the shelf ends up short (the last row above), so it proposes one
draft purchase order to refill to the minimum. A draft in SCO is not a sent order: Sam sends it if the late Santas trucks
don't turn up at receiving, and drops it if they do.

**First shortage: `Sat Dec 12` in Do this first, `Dec 9` in the outlook.** Two different demands. Do this first uses
SCO's demand plan (the baskets the stores are forecast to need each day, through the BOM) against stock on hand: up to
**144 baskets a day ($8,229 a day)** can't be built from Sat Dec 12 if the overdue trucks don't arrive. The outlook uses
the store orders already booked, filling them from the shelf in committed-ship-date order, and gives the ship date of the
first order the shelf can't fill:

| | Candy Canes (`PART001`) | Gingerbread Cookies (`PART004`) | Dark Chocolate Santas (`PART008`) |
|---|---|---|---|
| First shelf runs short | Dec 9 | Dec 23 | Dec 22 |

For Candy Canes the booked orders already reach past the shelf, so that date is in the past on the data's Friday:
15 of its 280 waiting orders are already past their committed ship date: late in every option. For the other two, the
booked orders use up the shelf later than the forecast does. The forecast date says when new baskets stop; the outlook
date says which customers to call.

<a name="judged-code-and-the-demo"></a>**The demo runs the judged code.** A clean `podman build` of commit `2afdec0` (the
last commit before the code freeze) gives image `0b1088088db7`, the image the live demo runs: the commits after `8a28f7c`
change only `README.md`, `DETAILS.md`, `docs/` and `tests/`, which `.dockerignore` keeps out of the image.

| # | Task | What we built | Where |
|---|------|---------------|-------|
| 1 | Supplier on-time KPI | Two SCO Business KPIs, each by supplier, carrier and week: **kept its promise** `SupplierOnTimeDelivery` (by the supplier's committed date: **59.6%**, 994 of 1,667) and **met our need** `SupplierNeedDateMet` (by the PO requested date: **82.8%**, 1,381 of 1,667), plus issue KPI `InboundShipmentsLate` | `src/CrunchCo/BI`, `kpi/` |
| 2 | Next-expiring lot API | `GET /crunchco/api/lots/next/{item}`: the in-stock lot that expires next, skipping expired lots and lots that expire within 3 weeks; clear 400/404 errors; unit tests | `src/CrunchCo/API/Lots.cls` |
| 3 | Humidity alerts | Open-Meteo weather ingested by an SCO Data Integration production (service, process, HTTP operation); damp spells become SCO Issues. **Demo mode** (default) replays real weather lined up with the data's date; **live mode** uses today's forecast | `src/CrunchCo/Humidity` |
| 4 | Warehouse dashboard | 7 cubes, 8 SCO KPIs, a one-screen web dashboard with a ranked "Do this first" list where every entry says **what waiting costs** (units, dollars from the dataset's own price fields, and the deadline, with the arithmetic one click away) and whose buttons write Sam's decisions back into SCO (close the SCO issue with a note, draft a purchase order for a part that is still short once the trucks due in time are counted, re-checked just before it writes), plus the same data as an IRIS BI dashboard, and Sam's supplier calls as a Tableau report (external BI, section 8) | `web/`, `src/CrunchCo/API/Cost.cls`, `src/CrunchCo/API/Actions.cls`, `src/CrunchCo/BI/Dashboard.cls`, `bi/` |
| + | Community idea [DPI-I-772](https://ideas.intersystems.com/ideas/DPI-I-772) | Production error stats: errors grouped by item and error type, as a cube, an SCO KPI and a dashboard panel | `src/CrunchCo/BI/IntegrationCube.cls` |
| + | Shortage outlook (depth) | For each late inbound truck, the open store orders it will short: a ranked outlook of which SKUs and stores go short, by when, from live SCO data, and for each short SKU three options (wait, reorder from another supplier, rush) with the date, the money and the orders each keeps on time (section 9) | `src/CrunchCo/API/Outlook.cls`, `GET /crunchco/api/outlook` |

## Sam's Monday morning (the demo script)

1. **Open the dashboard** (`/crunchco/index.html`). The header says what Sam is looking at: data as of
   **Fri 11 Dec 2026, 07:00**, weather **demo replay**. Six tiles show the SCO KPIs, each with its definition in plain words:
   suppliers kept their promise **59.6%** (994 of 1,667 deliveries came by the date the supplier committed), deliveries by
   our need date **82.8%** (1,381 of 1,667 came by the date our purchase order asked for), stock too old to ship to stores
   **54%** (66,280 of 122,783 units expire before Jan 1; stores need 21 days), **157** late store orders, **27** inbound
   trucks past the date we asked for ([23 are also past the supplier's promise](#how-we-count-late-trucks)), and the
   highest estimated dock humidity over the next 48 h (**77%**, alert at 65%).
2. **Read "Do this first".** The list is ranked from the KPIs and the open SCO issues, so Sam doesn't have to work out
   what matters most. On the contest data in demo mode it says, in order:
   1. Ship 93 overdue store orders ($8,673). They missed the ship date we committed to; pack them first with the lot the FEFO API picks.
   2. Damp air at the docks Sat Dec 12 10:00 to Sun Dec 13 10:00 (est. 77% RH): keep the dock doors shut, move cookies and candy canes away from the doors.
   3. 4 items below minimum stock (worst: Candy Canes, 70 shippable vs 700): the inbound trucks are past their ETA, so check receiving first.
   4. and 5. Call Golden Oven Bakery (kept 56.5% of its promises, 63.7% came by our need date) and Prairie Crunch
      Snacks (57.3%, 59.6%): they miss both.
   6. Ask the other four suppliers for delivery dates they can keep: they kept only 55.6-67% of their promises, but
      89.5-97.4% still came by the date we needed.
   7. to 9. Pull 5,091 expired units; mark down the 61,189 units that expire before Jan 1; warn stores about 64 late deliveries.

   Under each entry, **If it waits** says what waiting costs (for the overdue orders: 173 baskets, $8,673, today) and
   **How it adds up** opens the arithmetic ([table](#review-questions-answered)).
3. **Act on it from the list.** On the damp-air entry, **Done: close the SCO issue** closes the humidity issue in SCO
   with Sam's note; on the stock entry, the re-check counts the trucks due in time and the open orders: three of the four items
   need no PO ("No PO needed for Candy Canes (12 ct)"), and **Draft PO: 360 x Dark Chocolate Santas** creates purchase order
   `CC-DRAFT-PART008-20261211` (status Draft, 360 units, from Cocoa Ridge Chocolatiers, the supplier that keeps its
   promises best among those we bought it from). Each button first shows what will be written; just before writing, the
   server checks stock, open orders and truck ETAs again and writes nothing if the numbers moved; a second click
   answers "already done" instead of writing twice.
4. **Pick the lot to pack.** In "Which lot do we pack?" choose an item: the card shows the lot to take, the next two lots,
   and how many expired or too-soon lots it skipped. The same answer is available to the packing line as a REST call.
5. **Look at the details.** Supplier bars for both on-time measures with the 80% / 90% thresholds and both by delivery week, the 48 h dock humidity curve with the 65% line,
   stock and expiry per item with inbound ETAs, late store orders, revenue by gift basket, and integration health.
6. **Weather.** "Refresh weather" runs the humidity integration in the SCO production. "Use live weather" switches to
   today's real Open-Meteo forecast (the stock and order data stay at 11 Dec); "Use demo weather" switches back. Each
   switch closes the other mode's humidity issues, so SCO never mixes the two.
7. **Open SCO itself.** The KPIs are in SCO's KPI API (`/api/SC/scbi/v1/kpi/...`), the late orders, late inbound shipments
   and damp spells are SCO Issues (`SC_Data.Issue`), and the IRIS BI dashboard *CrunchCo/Monday Morning* shows the cubes.

## Review questions, answered

**Which supplier on-time number is right, 59.6% or 82.8%?** Both: they answer different questions, so both are SCO
Business KPIs, each with supplier, carrier and week breakdowns, and both are on the web dashboard and the IRIS BI
dashboard with a one-line definition.

| SCO KPI | Counts a delivered shipment as on time when it arrived... | Contest data |
|---------|------------------------------------------------------------|--------------|
| `SupplierOnTimeDelivery`, **kept its promise** | on or before the delivery date the supplier **committed** to | **994 of 1,667 = 59.6%** |
| `SupplierNeedDateMet`, **met our need** | on or before the delivery date our purchase order **requested** | **1,381 of 1,667 = 82.8%** |

The gap is in the data: in 958 of the 1,667 deliveries the supplier committed to a date earlier than the one we asked
for, and 522 of those missed the supplier's own date while still arriving in time for us. "Do this first" ranks supplier calls by the promise
measure, because Sam plans receiving on what suppliers commit to; a supplier that misses both gets its own call
(Golden Oven Bakery 56.5% / 63.7%, Prairie Crunch Snacks 57.3% / 59.6%), the others get one grouped "give us dates you
can keep". Evidence: SCO's own KPI API, `GET /api/SC/scbi/v1/kpi/values/SupplierOnTimeDelivery?expandDimension=supplier` (the command is under [How each part works](#1-supplier-on-time-delivery-cube--two-kpis))
(each value carries `rawValue` and `baseValue`); the unit tests pin 994 and 1,381 of 1,667 through SCO's KPI API, by
supplier, carrier and week, and again in plain SQL ([details](#1-supplier-on-time-delivery-cube--two-kpis)).

<a name="how-we-count-late-trucks"></a>
**How many inbound trucks are late — 27 or 23?** Both, and (like the two supplier numbers above) they answer different
questions. A supply shipment still in transit is counted late two ways:

| Count | A truck in transit is late when its ETA is after... | Where it shows | Contest data |
|-------|-----------------------------------------------------|----------------|--------------|
| **past the date we asked for** | the date our purchase order **requested** (our need date) | the header KPI `InboundShipmentsLate` ("Inbound arriving late") | **27** |
| **past the supplier's promise** | the date the supplier **committed** to | the "whom to call" count (dashboard entries 4–6, and the Superset report) | **23** |

**19 trucks are both.** The two differ because our requested date and the supplier's committed date are rarely the same
day: **8** are late to us while still within the supplier's (later) promise, and **4** broke the promise but still arrive
by the date we asked for — so **27 = 19 + 8** and **23 = 19 + 4**. Neither number is wrong; they measure against
different dates. The dashboard shows the reconciliation in one line under the supplier chart ("Late trucks, two ways"),
and the API returns it at `/crunchco/api/monday` → `lateTrucks`
(`{pastNeedDate:27, pastPromise:23, both:19, needOnly:8, promiseOnly:4}`, `CrunchCo.API.Monday.LateTrucks`). The two
counts, from the same in-transit shipments:

```sql
-- 23: in transit, ETA after the date the SUPPLIER committed to (the "whom to call" count)
SELECT COUNT(*) FROM SC_Data.SupplyShipment
 WHERE actualTimeOfArrival IS NULL AND CAST(estimatedTimeOfArrival AS DATE) > CAST(committedTimeOfArrival AS DATE);
-- 27: in transit, ETA after the earliest date WE asked for (the SCO issue KPI InboundShipmentsLate)
SELECT COUNT(*) FROM SC_Data.SupplyShipment s
 WHERE s.actualTimeOfArrival IS NULL AND CAST(s.estimatedTimeOfArrival AS DATE) >
   (SELECT MIN(CAST(po.requestedDeliveryDate AS DATE)) FROM SC_Data.SupplyShipmentLine l
     JOIN SC_Data.PurchaseOrder po ON po.uid = l.purchaseOrderId WHERE l.supplyShipmentId = s.uid);
```

Test: `CrunchCo.Tests.Suppliers:TestLateTrucksReconcile` pins 27/23/19/8/4 three ways — the live rule
(`Monday.LateTrucks`), the SCO cube (the KPI value and the per-supplier whom-to-call sum), and the two SQL counts above.
`tests/readme_numbers.py` re-checks them against the running app.

**Does the dashboard change anything in SCO?** Yes. "Close the SCO issue" closes the humidity issue through SCO's own
`CloseIssue` with Sam's note, and "Draft PO" creates a draft purchase order and its line through SCO's data API classes,
both after a confirm panel, idempotent, role-checked, CSRF-safe and audited ([details](#6-write-back-sams-decisions-go-into-sco)).

**What waiting costs, on the contest data:** the 93 overdue store orders are 173 baskets and **$8,673**, and 7 of them are due
at the stores today; the four short parts mean up to **144 baskets a day ($8,229 a day)** can't be built from Sat Dec 12 if
the overdue trucks don't arrive; and **20,531 units** ($91,646 at purchase cost) expire within a week, the first lot on Sat Dec 12.
Every entry shows its numbers and how they add up (all nine in the table below).

**What does waiting cost on each entry?** Under every entry, "If it waits" gives the units at risk, the money at risk and
the deadline (when it starts to hurt), and "How it adds up" shows the arithmetic. Money comes only from price fields that
are in the dataset: a part's purchase cost is `PurchaseOrderLine.value / quantity`, a gift basket's price is
`SalesOrderLine.value / quantity`, and a store order's value is `SalesOrder.orderValue`. Nothing is estimated.

| # | Do this first | If it waits | Money at risk | Deadline |
|---|---------------|-------------|---------------|----------|
| 1 | Ship 93 overdue store orders | 173 baskets | $8,673 store order value | today: 7 are due at the store, 11 are already late there; 16 more orders ($1,805) join tomorrow |
| 2 | Damp air at the docks | 43,731 cookie and candy units | $231,271 at purchase cost (upper bound: the data has no bin locations) | Sat Dec 12 10:00, when the damp air arrives |
| 3 | 4 items below minimum stock | up to 144 baskets a day can't be built | $8,229 a day in basket sales | Sat Dec 12: Candy Canes, Gingerbread Cookies and Dark Chocolate Santas run short |
| 4 | Call Golden Oven Bakery | 1,760 units on 3 late trucks | $9,685 at purchase cost | Sat Dec 12: 2 trucks are needed, ETAs Sun Dec 13 to Tue Dec 15 |
| 5 | Call Prairie Crunch Snacks | 3,460 units on 7 late trucks | $15,563 at purchase cost | overdue: 3 of the 7 trucks are past the date we needed |
| 6 | Ask 4 suppliers for dates they can keep | 7,230 units on 13 late trucks | $41,745 at purchase cost | overdue: 9 of the 13 trucks are past the date we needed |
| 7 | Pull 5,091 expired units | 5,091 expired units | $24,601 at purchase cost, already written off | today, before the next pick |
| 8 | 61,189 units expire before Jan 1 | 20,531 units expire within a week | $91,646 at purchase cost | Sat Dec 12 12:47: the first of these 15 lots expires |
| 9 | Warn stores about 64 late deliveries | 141 baskets arriving late | $7,369 store order value | today: the next delivery we promised a store falls due, 40 are already past their date |

The "late trucks" in entries 4–6 count shipments in transit whose ETA is past the date the **supplier** promised
(3 + 7 + 13 = **23**, the "whom to call" measure); the header KPI counts **27** past the date **we** asked for. The two
reconcile above — [How many inbound trucks are late](#how-we-count-late-trucks).

Worked by hand, entry 3: Candy Canes go into the Gingerbread House Kit Basket (x1, planned 420 in 30 days = 14 a day) and
the Winter Wonderland Grand Basket (x2, 350 in 30 days = 11.67 a day), so the plan uses 37.33 a day; 70 on hand last
through Friday and run short on Saturday. That day five baskets need a part that has run short:
120/7 x $39.99 + 400/7 x $59.99 + 14 x $44.99 + 11.67 x $89.99 + 310/7 x $54.99 = $8,228.56 a day.
The unit tests pin this case and the others ([details](#7-what-waiting-costs)).

**How do I run it?** One command, `docker compose up -d --build`, then open http://localhost:52773/crunchco/index.html
(superuser / SYS). The build installs everything (dataset, cubes, KPIs, issues, production, dashboards);
`scripts/smoke.sh` then checks 32 things over HTTP, including both KPI counts and a cost on every entry.
On a clean machine with nothing cached, the whole install took **4 min 31 s** from the command to a healthy dashboard:
79 s to pull the SCO image, 188 s to build and start, 4 s until the health check answered (measured 2026-12-19 with
`scripts/measure_install.sh --empty-store` on an x86_64 VM with 12 vCPU and 23 GB RAM, podman 5.7.0; the 17 dataset
files were already in `data/dataset`, so the build checked their SHA-256 instead of downloading them; record in
`tests/install-time.txt`). `tests/e2e/run.sh` then clicks both write-back buttons in a real browser and checks the
result through SCO's own data API (44 checks, [recorded run](tests/e2e/recorded-run.txt)).

## Questions a reader might ask

Each one is answered with a file, a number or a test you can run:

| Question | Answer | Evidence |
|-----------|--------|----------|
| "Why do two places on the screen give different late-truck counts?" | 27 trucks are in transit past the date **we** asked for (SCO KPI `InboundShipmentsLate`); 23 are past the date the **supplier** promised (the "whom to call" count). 19 are both: **27 = 19 + 8**, **23 = 19 + 4**. Neither is wrong; they measure against different dates, and the dashboard now says so in one line. | [How we count late trucks](#how-we-count-late-trucks) · `CrunchCo.API.Monday.LateTrucks` · test `CrunchCo.Tests.Suppliers:TestLateTrucksReconcile` · `/crunchco/api/monday → lateTrucks` |
| "Can I check the core loop with one command?" | `./scripts/poc.sh` reads the dashboard's decision, shows the server refusing a PO the trucks already cover and one whose quantity is stale (HTTP 409, nothing written), POSTs the proposed purchase order into SCO through SCO's own API, proves it persisted (audit trail + an idempotent re-POST that comes back `alreadyDrafted`), then closes the humidity issue. Exits non-zero if any step fails. | [One-command PoC](#one-command-poc) (expected output shown) · `scripts/poc.sh` |
| "What do the late trucks cost the stores?" | The shortage outlook turns the inbound-late KPI into a bill: **362** open store orders (782 baskets, **$40,342**) across **all 10 stores** can't ship from stock on hand for 3 SKUs, and the stock is on **48** inbound trucks already past their ETA. To be exact: of **110** inbound shipments in transit, **48** are already past their ETA, and **13** of those carry one of the three short parts. | [Section 9](#9-shortage-outlook-open-orders-waiting-on-a-truck) · `/crunchco/api/outlook` · tests `CrunchCo.Tests.Outlook` |
| "Is there anything beyond the four tasks?" | A new endpoint, KPI panel and projection: for every open store order it walks demand (order → BOM → part) against stock on hand plus each inbound shipment's ETA, and names the orders, SKUs and stores that go short and the truck each waits on. It even separates "below the reorder minimum" (static) from "short against real open orders" — Gingerbread House Kit is the first but not the second. | [Section 9](#9-shortage-outlook-open-orders-waiting-on-a-truck) · `src/CrunchCo/API/Outlook.cls` · test `CrunchCo.Tests.Outlook:TestShortSkus` |
| "Is anything invented?" | No. Money comes only from dataset price fields (`PurchaseOrderLine.value/quantity`, `SalesOrderLine.value/quantity`, `SalesOrder.orderValue`); demand from `DemandPlan` and `BOM`. `tests/readme_numbers.py` re-derives every number in this document from the running app and fails on a planted wrong one. | `tests/readme_numbers.py` · section 7 |
| "Does it only reorder to a threshold? What about the trucks already on the way?" | No. Before it drafts a purchase order it projects the shelf to the day the order would arrive: stock + trucks due by then that are not past their ETA - what the open store orders still need. For Candy Canes that is 70 + 1,368 - 676 = 762 against a minimum of 700, so no PO; only Dark Chocolate Santas stays short and gets one. For each short SKU the outlook also compares waiting, reordering elsewhere and a rush, with the date, the money, the orders each keeps on time and the slip at which each starts to beat waiting. | [Section 6](#6-write-back-sams-decisions-go-into-sco) · [Options](#options-wait-reorder-or-rush) · tests `CrunchCo.Tests.WriteBack:TestRecheckCovered`, `CrunchCo.Tests.Outlook:TestOptions` |
| "The demo contradicts itself: four items below minimum but one purchase order; Santas 'draft PO' in one panel and 'wait' in another; the first shortage on `Dec 9` in one place and `Sat Dec 12` in another." | Each pair answers a different question, and both numbers in each pair come from the same SCO data: below the minimum vs still short after the trucks due in time; will the open orders ship vs will the shelf stay at its minimum; the demand plan vs the orders already booked. The arithmetic for all three is in one place. | [Three pairs of numbers](#three-pairs-of-numbers-that-look-like-they-disagree) · `src/CrunchCo/API/Actions.cls` (re-check) · `src/CrunchCo/API/Outlook.cls` · `src/CrunchCo/API/Cost.cls` · tests `CrunchCo.Tests.WriteBack`, `CrunchCo.Tests.Outlook`, `CrunchCo.Tests.Cost` |
| "Why does the expiring stock rank below the overdue store orders?" | The list is ordered by a fixed score per kind of entry, not by money. Part of that is deliberate and part is a gap in the judged code; both are written down, with the numbers. | [What it does not do](#what-it-does-not-do) · `src/CrunchCo/API/Monday.cls` (`Actions`) |
| "Why not SCO's own Scenario Analysis and Workflow?" | The options run on SCO's live tables inside the app, and the server re-checks before it writes, which is what lets it refuse a covered or stale purchase order. The trade-off is that the options are not saved as SCO scenarios. | [What it does not do](#what-it-does-not-do) · `src/CrunchCo/API/Outlook.cls` · `src/CrunchCo/API/Actions.cls` |
| "Is the live demo the judged code?" | Yes. A clean build of commit `2afdec0` gives the same image id as the one the demo runs; the later commits touch only `README.md`, `DETAILS.md`, `docs/` and `tests/`, which the Docker build ignores. | [The demo runs the judged code](#judged-code-and-the-demo) · `.dockerignore` · `demo/run_demo.sh` |
| "What does it show that a dashboard of thresholds can't?" | Purchase orders refused by the server when the trucks cover them or the numbers moved (both HTTP 409, nothing written), the one order still needed written into SCO and read back, wait vs reorder vs rush with the slip at which each wins, and the cost of waiting on every entry. Every number in this document is re-derived from the running app by a test that fails on a planted wrong one. | [Why this beats a threshold dashboard](#why-this-beats-a-threshold-dashboard) (two curl calls against the live demo) · `scripts/poc.sh` · `tests/readme_numbers.py` |
| "Can a juror check the demo without signing in, or without JavaScript?" | Yes. The demo page is put together on the server with every number already in it (KPI tiles, "Do this first", the shortage outlook, stock, orders), so curl or a reader view shows the data; with JavaScript the same page redraws from the live API and the write-back buttons work. Nobody signs in. | [Online demo](#online-demo) · `demo/snapshot.py` · `demo/tests/gate_test.py` (with a control: the plain app page must fail the same checks) |
| "Can the BI report be checked without Tableau or JavaScript?" | Yes. Tableau Public serves a static image of the published dashboard, the workbook itself is in the repository, and both are linked from the bonus table. | [Tableau](#tableau-sams-supplier-calls) · `bi/tableau/` |

**Bonuses:** every row of the [bonus table](#bonus-table) is claimed, each with a link you can open. We claim BI on
Tableau only (the organisers accept Power BI and Tableau); the Apache Superset report in section 8 is an extra, not a
claim.

## How each part works

### 1. Supplier on-time delivery (cube + two KPIs)

"On time" has two honest answers in this dataset, because every supply shipment carries two dates: the date our
purchase order asked for (`RequestedDeliveryDate`) and the date the supplier committed to (`CommittedDeliveryDate`).
In 958 of the 1,667 delivered shipments the supplier committed to a date *earlier* than the one we asked for. So we
report both, as two SCO Business KPIs on the same cube, with the definition on screen next to each number:

| Measure | SCO KPI | Definition (compared by day) | Contest data, 1,667 delivered shipments |
|---------|---------|------------------------------|------------------------------------------|
| **Kept its promise** (leads) | `SupplierOnTimeDelivery` | delivered on or before the **committed** delivery date | **59.6%** (994) |
| **Met our need** | `SupplierNeedDateMet` | delivered on or before the **requested** delivery date of its purchase order | **82.8%** (1,381) |

| Supplier | Kept its promise | Met our need |
|----------|------------------|--------------|
| North Pole Confections | 55.6% (169 of 304) | 94.4% (287) |
| Golden Oven Bakery | 56.5% (165 of 292) | 63.7% (186) |
| Prairie Crunch Snacks | 57.3% (153 of 267) | 59.6% (159) |
| Ribbon & Box Packaging | 60.2% (162 of 269) | 97.4% (262) |
| Harvest Hollow Nut Co. | 61.8% (160 of 259) | 92.7% (240) |
| Cocoa Ridge Chocolatiers | 67.0% (185 of 276) | 89.5% (247) |

By delivery week, promises kept fell from 100% (week 47) to 70%, 58% and 21% (week 50, the week of the snapshot),
while deliveries by our need date went 98%, 84%, 84%, 72%. These are the values SCO's KPI API returns; it rounds a
percentage up to the next whole number, so read them as ceilings.

**Which one leads "Do this first", and why.** *Kept its promise* decides who gets a call. Sam plans on what suppliers
commit to: the committed date is what he books dock slots, receiving crews and store baskets against, so a missed
commitment breaks his plan even when the goods still arrive before our own deadline. It is also the common definition of
supplier on-time delivery (against the confirmed date), and the one the supplier controls. *Met our need* says how much a miss hurt, so it
sets how urgent the call is:

- below 80% on both (Golden Oven Bakery, Prairie Crunch Snacks): one call each, near the top of the list, with the
  number of their shipments on the road that will miss the new promise;
- below 80% on promises only (the other four): one entry, "ask for delivery dates they can keep", and plan their dock
  slots on our requested date until their promises improve.

**How it is built.**

- Cube `CrunchCoSupplierDelivery` (one fact per supply shipment): dimensions supplier, arrival (Delivered / In transit),
  `promise` (Kept / Missed / In transit - will miss / In transit - on track), `otd` (met our need: On time / Late /
  In transit - late / In transit - on track), carrier and delivery week; measures `%COUNT`, `missedPromises`,
  `daysLateVsCommitted`, `lateShipments`, `daysLate`; a detail listing of shipments with both dates.
- Cube `CrunchCoSupplierDelivered` inherits all of that and keeps only delivered shipments. The two percentage KPIs use
  it, because a percentage KPI breakdown in SCO 2026.1-1.7.3 fails with HTTP 500 `<DIVIDE>` when one member of the
  breakdown has no delivered shipment (the empty delivery week of the shipments still in transit).
- SCO KPIs **`SupplierOnTimeDelivery`** (`[promise] = Kept` over `[arrival] = Delivered`) and **`SupplierNeedDateMet`**
  (`[otd] = On time` over `[arrival] = Delivered`): percentage, breakdowns `supplier`, `carrier` and `week`, watch below
  90%, act below 80%. SCO rounds the value (60 and 83); the dashboard shows one decimal from SCO's own counts
  (`details.rawValue` / `details.baseValue`).
- SCO issue KPI **`InboundShipmentsLate`**: shipments still on the road with an ETA after the date we asked for. SCO
  creates one issue per shipment (27).
- The IRIS BI dashboard has both percentages by supplier and by delivery week.

```bash
curl -u superuser:SYS -G http://localhost:52773/api/SC/scbi/v1/kpi/values/SupplierOnTimeDelivery -d expandDimension=supplier
curl -u superuser:SYS -G http://localhost:52773/api/SC/scbi/v1/kpi/values/SupplierNeedDateMet -d expandDimension=week
```

Until 19 December `SupplierOnTimeDelivery` measured against the requested date (82.8%); that measure is now
`SupplierNeedDateMet`, and the installer updates an existing definition in place.

### 2. Next-expiring lot REST API (FEFO)

```
GET /crunchco/api/lots/next/{item}[?asOf=YYYY-MM-DD&minDays=N]
GET /crunchco/api/lots/next?item={item}
GET /crunchco/api/lots/{item}            every lot with its status (eligible / expired / tooSoon)
```

A lot is **eligible** when it is in the warehouse (`LOC-WARE-001`), its quantity is above 0, and its expiration date is
on or after `asOf + minDays`. The defaults are `asOf = 2026-12-11` and `minDays = 21` (3 weeks), so the cutoff is
**2027-01-01**: a lot that expires on Jan 1 still ships. The answer is the eligible lot with the earliest expiration
date (a lot without one sorts last), plus the next two choices and what was skipped:

```bash
curl -u superuser:SYS http://localhost:52773/crunchco/api/lots/next/PART003
```
```json
{"item":{"id":"PART003","name":"Butter Sugar Cookies (12 ct)"},"asOf":"2026-12-11","minShelfLifeDays":21,
 "shipCutoff":"2027-01-01",
 "lot":{"lotId":"111f92ef-a269-4ef6-8e60-475015b0d418","quantity":2960,"expirationDate":"2027-01-11","daysToExpiry":31,...},
 "skipped":{"expired":{"lots":0,"quantity":0},"tooSoon":{"lots":5,"quantity":18894}},
 "nextLots":[{"expirationDate":"2027-01-18","quantity":2960,...},{"expirationDate":"2027-01-19","quantity":3480,...}]}
```
(shortened: each lot also has `lotNumber`, `uom`, `locationId` and `status`)

| Case | HTTP | `error.code` |
|------|------|--------------|
| missing or malformed item id (allowed: 1-64 of `A-Z a-z 0-9 . _ -`) | 400 | `BAD_ITEM` |
| `asOf` not a real `YYYY-MM-DD` date | 400 | `BAD_DATE` |
| `minDays` not 0-365 | 400 | `BAD_MIN_DAYS` |
| unknown item | 404 | `ITEM_NOT_FOUND` |
| no stock at all (for a gift basket, the response lists its BOM components) | 404 | `NO_STOCK` |
| stock exists but every lot is expired or too close to expiry | 404 | `NO_SHIPPABLE_LOT` (with what was skipped) |
| no or wrong credentials | 401 | |

Item ids are matched case-insensitively. Errors never include stack traces or SQL.

### 3. Humidity alerts (Data Integration + Issues)

**Source.** [Open-Meteo](https://open-meteo.com/) hourly weather (temperature, relative humidity, dew point,
precipitation) for the warehouse's coordinates in Harrisburg, PA. No API key is needed. Data is CC BY 4.0, by Open-Meteo.

**Two weather modes, both labelled on screen.** The contest data is a snapshot of Friday 11 December 2026, but the real
weather is whatever today is. Showing today's forecast next to the 11 December stock would tell two stories, so:

| Mode | What it uses | "Now" | When |
|------|--------------|-------|------|
| **demo** (default) | `data/weather/open-meteo-harrisburg-dec2020-replay.json`: the **real** hourly weather at the warehouse for 8-14 December 2020 from the Open-Meteo historical archive, re-dated by 6 years to 8-14 December 2026. Values are unchanged; 11 Dec 2020 was also a Friday, so the weekdays match. | the demo clock, Fri 11 Dec 2026 07:00 | demos, reviews, the video |
| **live** | today's Open-Meteo forecast through the production (falls back to `open-meteo-harrisburg-recorded.json`, a forecast we recorded on 2026-12-06, when Open-Meteo is unreachable) | the fetch time | running it for real |

We picked December 2020 because it has the kind of event the alert exists for, starting inside the 48 h window: a damp spell from
Sat 12 Dec 10:00 to Sun 13 Dec 10:00 peaking at an estimated 77% dock RH (we looked at 8-14 December of 2017-2025; six
of those nine years had at least one damp spell that week). Switch with the "Use live weather" / "Use demo weather" button or
`POST /crunchco/api/humidity/refresh?mode=live|demo`. Readings are stored per source, so the two modes never mix, and a
switch closes the other mode's open humidity issues (`resolutionType` `noLongerValid`, note "Weather mode switched to ...").
Demo issues are visibly marked: uid `HUM-LOC-WARE-001-DEMO-...`, description starting with `[Demo replay]`, and the demo
clock in `issueData.raisedAt` / `updatedAt` (SCO stamps `recordCreatedTime` itself with the real time).

**Production.** The installer adds three items to SCO's own production `SC.Core.BP.SCDefaultProduction`:

| Item | Class | Role |
|------|-------|------|
| CrunchCo Humidity Service | `CrunchCo.Humidity.Service` | timer, every hour (`CallInterval=3600`), setting `Source=auto` (follow the weather mode) |
| CrunchCo Humidity Process | `CrunchCo.Humidity.Process` | demo: reads the replay file; live: asks the operation for the forecast and falls back to the recorded file if the call fails; then stores readings, finds spells, syncs issues, rebuilds the humidity cube |
| CrunchCo Open-Meteo | `CrunchCo.Humidity.OpenMeteoOperation` | HTTP operation (`EnsLib.HTTP.OutboundAdapter`, TLS), 1 MB response cap |

`POST /crunchco/api/humidity/refresh[?mode=demo|live]` runs the pipeline on demand (rate-limited to once per 30 s).

**Threshold (documented choice).** Outdoor relative humidity is the wrong signal in December: cold air at night is
often at 90%+ RH while holding very little water. What softens cookies and makes candy canes sticky is moist air entering
a dock zone that is warmer than outside. So we estimate the **dock relative humidity** from the outdoor **dew point** and
a dock temperature of **13 °C**:

`dock RH = 100 × e_s(dew point) / e_s(13 °C)` (Magnus formula, capped at 100%)

- **Threshold: 65% dock RH** for **3 or more consecutive hours** creates an SCO Issue (category `Humidity`,
  trigger type `externalEvent`, impacted object = the warehouse location).
- **Severe: 80%** peak sets severity 3 (else 2). Urgency is 3 if the spell starts within 12 h, 2 within 36 h, else 1.
- An issue is updated, not duplicated, on every refresh. If a spell that has not started disappears from the forecast,
  its issue is closed as `noLongerValid`. A spell that has started stays open until someone checks the dock and closes it.
- All of these are settings (`CrunchCo.Config`: `humidityThreshold`, `humiditySevere`, `humidityMinHours`, `dockTempC`)
  that can be overridden in `^CrunchCo.Config`.

The weather logic (parsing, dew point to dock RH, spell detection) is **Embedded Python**
(`CrunchCo.Humidity.Analyzer`, `[Language = python]`). So is the dataset loader (`CrunchCo.Setup.Loader`).

### 4. Dashboard (cubes + KPIs + one screen)

| Tile / panel | SCO KPI | Cube |
|--------------|---------|------|
| % inventory expiring (expired or expires within 21 days, so it can't ship) | `ExpiringInventoryPct` (watch 10%, act 25%) | `CrunchCoInventory` |
| # late store orders (committed ship date passed and not shipped, or in transit past the committed delivery date) | `LateSalesOrders` (issue KPI, one SCO issue per order) | `CrunchCoSalesOrders` |
| Revenue by gift basket | `RevenueByProduct` | `CrunchCoSalesLines` |
| Supplier on-time delivery: kept its promise, and met our need (two tiles, bars per supplier, both by week) | `SupplierOnTimeDelivery`, `SupplierNeedDateMet` | `CrunchCoSupplierDelivered` (delivered shipments of `CrunchCoSupplierDelivery`) |
| Dock humidity, next 48 h, and open humidity issues | `WarehouseDampRisk` (watch 65%, act 80%) | `CrunchCoHumidity` |
| Integration health: production errors by item and error type, last 24 h | `IntegrationErrors` (watch 1, act 5) | `CrunchCoIntegrationEvents` |

The web page reads one endpoint, `GET /crunchco/api/monday`, which collects the KPI values through SCO's KPI API, the
open issues from `SC_Data.Issue`, and the stock and order details, and ranks the actions. It is a static page (no
framework, no external requests) and works on a phone. The same cubes are also in an IRIS BI dashboard:
`/csp/sc/_DeepSee.UserPortal.DashboardViewer.zen?DASHBOARD=CrunchCo/Monday%20Morning.dashboard`.

| Desktop | Phone | IRIS BI |
|---------|-------|---------|
| ![desktop](docs/screenshots/dashboard-desktop.png) | ![mobile](docs/screenshots/dashboard-mobile.png) | ![IRIS BI](docs/screenshots/iris-bi-dashboard.png) |

**Dates.** The contest dataset is a snapshot "as of" 2026-12-11, so stock, orders and shipments are judged against
that date (`CrunchCo.Config` `asOf`; set it to `live` to use the real date). Weather follows the weather mode (above):
in demo mode it is lined up with 11 Dec 07:00, in live mode it is today's forecast and the header says so. Integration
health is always real time, because it is about the system running now.

### 5. Community idea: production error stats ([DPI-I-772](https://ideas.intersystems.com/ideas/DPI-I-772))

The idea (status *Community Opportunity*) asks for an "error stats" visualizer for a production: when thousands of
messages fail, show how many errors there are and how many of the same type, instead of opening them one by one.
For Sam this matters because the humidity alerts depend on the weather feed: if Open-Meteo is unreachable, the
alerts quietly run on the last good forecast. What we built:

- `CrunchCo.BI.Util.ErrorSignature` (Embedded Python) turns an error text into its **type** by removing numbers, ids,
  GUIDs and quoted values, so `Unable to open TCP/IP socket to server x:443` and `...:444` count as one type, while the
  error code (`ERROR #6059`) is kept.
- Cube `CrunchCoIntegrationEvents` on the production event log (`Ens.Util.Log`, errors, warnings and alerts of the last
  7 days) with dimensions production item, error type, severity, age and day.
- SCO KPI **`IntegrationErrors`**: errors in the last 24 h, broken down by item and error type.
- The "Integration health" panel (counts by type, with an example message on hover) and a "Weather feed failing" entry
  in "Do this first" when errors come from our items. The IRIS BI dashboard has a pivot of the same cube.

To see it with real errors: `do ##class(CrunchCo.Setup.Demo).WeatherFeedOutage(1)` points the Open-Meteo operation at
`weather-feed-outage.invalid` (a reserved name that never resolves), then "Use live weather" makes the production call
it and log genuine socket errors and fallbacks. `WeatherFeedOutage(0)` restores it.

**The decision it changes for Sam.** Without it, a quiet humidity panel means either "dry docks" or "no fresh
forecast", and Sam cannot tell which. With it, a "Weather feed failing" entry appears in "Do this first" with the error type
and count (below the overdue orders, the damp-air and stock entries and the named supplier calls), so he knows the damp-spell list is running on the last good forecast and walks the docks with a
hygrometer before releasing chocolate lots, instead of trusting an alert list that cannot fire.

### 6. Write-back: Sam's decisions go into SCO

"Do this first" is not read-only. Two of its entries have buttons that change SCO through SCO's own API classes (the
same code behind SCO's REST endpoints), after a confirm panel that says exactly what will be written:

| Button | What it does in SCO | SCO API used |
|--------|---------------------|--------------|
| **Done: close the SCO issue** (damp-air entry) and **Dock checked: close the SCO issue** (after a spell) | closes the humidity issue in Issue Management with Sam's resolution note and user name (`resolutionType` `manual`); the next weather refresh leaves a spell that a person closed alone | `SC.Core.API.KPI.IssueApiImpl.CloseIssue` (`POST /api/SC/scbi/v1/closeissue/{id}`) |
| **Draft PO: 360 x Dark Chocolate Santas** (one per item below minimum stock that the trucks due in time don't cover) | creates a purchase order with status `Draft` and one line: what is still missing to the minimum on the day it would arrive, after the re-check below (rounded up to 10), from the supplier that keeps its delivery promises best among those the item was bought from (the Task 1 KPI), requested after that supplier's usual lead time, `dataSource` "CrunchCo Warehouse Monday" | `SC.Core.API.Data.PurchaseOrderApiImpl.CreatePurchaseOrder` and `PurchaseOrderLineApiImpl.CreatePurchaseOrderLine` (`POST /api/SC/scdata/v1/purchaseorders`, `/purchaseorderlines`) |

```bash
curl -u superuser:SYS -X POST -H 'Content-Type: application/json' \
     -d '{"issueId":"HUM-LOC-WARE-001-DEMO-20261212100000","note":"Dock doors kept shut, goods moved away from the doors."}' \
     http://localhost:52773/crunchco/api/actions/close-issue          # 200 {"result":"closed", ...}; again: "alreadyClosed"
curl -u superuser:SYS -X POST -H 'Content-Type: application/json' -d '{"item":"PART008","expectQuantity":360}' \
     http://localhost:52773/crunchco/api/actions/draft-po             # 201 {"result":"drafted", "purchaseOrder":{"uid":"CC-DRAFT-PART008-20261211", ...}, "recheck":{...}}; again: 200 "alreadyDrafted"
curl -u superuser:SYS -X POST -H 'Content-Type: application/json' -d '{"item":"PART001"}' \
     http://localhost:52773/crunchco/api/actions/draft-po             # 409 COVERED_BY_INBOUND: the trucks due in time cover Candy Canes; nothing written
curl -u superuser:SYS http://localhost:52773/crunchco/api/actions/log # audit trail, newest first
```

**The re-check before writing.** A shelf below its minimum is not yet a reason to buy: the stock may already be on a
truck. So the proposal, and again the server just before it writes, projects the shelf to the day the purchase order
would arrive (the supplier's usual lead time): *stock on the shelf + units on trucks due by then that are not past
their ETA - what all open store orders still need*. Trucks already past their ETA are not counted (they may not
come); the answer says how much they would add. On the contest data:

| Item | Shelf | + trucks due by Dec 21 | - open orders | = projected | Minimum | Result |
|---|---|---|---|---|---|---|
| Candy Canes (12 ct) | 70 | 1,368 | 676 | 762 | 700 | covered: no PO |
| Gingerbread Cookies (10 ct) | 303 | 1,261 | 652 | 912 | 580 | covered: no PO |
| Gingerbread House Kit | 480 | 1,892 | 254 | 2,118 | 950 | covered: no PO |
| Dark Chocolate Santas | 380 | 770 | 888 | 262 | 620 | short by 358: **Draft PO 360** |

If the projection reaches the minimum the server answers `409 COVERED_BY_INBOUND` and writes nothing; the dashboard
shows "No PO needed" with the same numbers instead of a button. If the quantity the user confirmed
(`expectQuantity`) is no longer what the live data gives, it answers `409 STALE_PROPOSAL` with the fresh proposal and
writes nothing; the dashboard reloads it to be confirmed again. Tests: `CrunchCo.Tests.WriteBack:TestRecheckCovered`
(a truck due tomorrow covers the gap: refused, nothing written; control: the same truck past its ETA is not counted)
and the stale and bad-quantity cases in `TestDraftPurchaseOrder`.

How it is kept safe:

- **Idempotent.** Closing a closed issue answers `alreadyClosed`; the draft PO id is fixed per item and business day
  (`CC-DRAFT-<item>-<yyyymmdd>`), so a second click answers `alreadyDrafted` and nothing is created twice.
- **Checked, not trusted.** After each SCO call we read the issue or the order back. SCO's `CloseIssue` answers "Successfully
  closed" and leaves the issue open when the note is longer than the 512 characters SCO stores, so we cap notes at 400
  and answer `502 SCO_DID_NOT_CLOSE` if the issue is still open. A purchase order whose line SCO refuses is deleted again.
- **Who may write.** The user needs `USE` on the IRIS resource `CrunchCo_Actions` (role `CrunchCoWarehouseLead`, created by
  the installer; `superuser` has it through `%All`). Anyone else gets `403 FORBIDDEN`; reading the dashboard still works.
- **CSRF-safe.** POST only (`GET` is `405`), body must be `application/json` (`415` otherwise, so a cross-site form
  cannot send it, and a cross-site script would need a CORS preflight this API never grants), a browser `Origin` or
  `Sec-Fetch-Site` from another site is refused (`403 CROSS_ORIGIN`). There is no session cookie to ride on: the
  dashboard sends the credentials itself in an `Authorization` header, the API sets no cookie, and its `401` carries no
  `WWW-Authenticate`, so the browser never stores the password on its own.
- **Bounded.** Body at most 4 KB (`413`), ids checked against a strict pattern, notes 1-400 characters without control
  characters, at most 20 write-backs per user per minute (`429`).
- **Audited.** Every request, refused ones included, is a row in `CrunchCo_Data.ActionLog` (time, user, action, target,
  outcome, HTTP status, detail, the request body); the issue itself carries the note and the user name.

### 7. What waiting costs

Each entry of "Do this first" carries a `cost` object in `GET /crunchco/api/monday` (`CrunchCo.API.Cost`):
`units` and `unitLabel`, `usd` and `usdLabel` (`null` when the data has no price for it), `deadline` (a date or date
and time, flagged `today` or `overdue` against the as-of date), `deadlineLabel`, `ifWait` and `math` (the arithmetic,
one line per step, shown under "How it adds up").

| Entry | Units | Money (dataset field) | Deadline |
|-------|-------|-----------------------|----------|
| Overdue store orders | baskets on those orders (`SalesOrderLine.quantity`) | `SalesOrder.orderValue` | today if any is due at or past its promised store delivery date, else the first such date; plus the orders that turn late tomorrow |
| Damp air | cookie and candy stock, shippable or too close to ship | units x purchase cost (`PurchaseOrderLine.value / quantity`); an upper bound, because the data has no bin locations | the start of the damp spell (after it: now) |
| Below minimum stock | gift baskets a day that need a part that has run short | baskets x price (`SalesOrderLine.value / quantity`), per day | the first day the planned demand (`DemandPlan.DailyDemand` x `BOM.quantity`) exceeds the shippable stock on hand |
| Supplier calls | units on in-transit shipments whose ETA is after the committed date | each line's units x its PO line's value / quantity | the earliest date we asked for on those shipments (overdue if passed) |
| Expired stock | expired units | at purchase cost, already lost: waiting adds no cost, only the risk of packing them | today, before the next pick |
| Too close to ship | units that expire within the next 7 days | at purchase cost | the first of those lots to expire |
| Late store deliveries | baskets on orders whose shipment arrives after the promised date | `SalesOrder.orderValue` | the next promised delivery date (and how many are already past it) |
| Weather feed failing | cookie and candy units that rely on the humidity alert | none: there is no price for a missed alert in the data, so `usd` is `null` | now |

The ranking itself is unchanged: costs explain each entry, they do not reorder the list. `CrunchCo.Tests.Cost` checks
the arithmetic by hand (for example 630 x $2.50 = $1,575, and 70 Candy Canes at 37.33 a day run short on day 1), then every
entry on the contest data, with SQL cross-checks of the totals. Control: with the BOM quantity left out of the demand,
6 assertions fail.

### 8. External BI: Tableau and Apache Superset on SCO's data

<a name="tableau-sams-supplier-calls"></a>
#### Tableau: Sam's supplier calls (the BI bonus claim)

`scripts/tableau-extract.sh` exports the two IRIS views, `CrunchCo_BI.WhomToCall` (one row per supplier, ranked) and
`CrunchCo_BI.SupplierShipment` (one row per shipment), from the running app to `bi/tableau/*.csv`; the files in the
repository are that export from a clean build (6 suppliers, 1,777 shipments). Tableau Public's web editor cannot open a
live connection to a server on your machine, so it works from this extract; with Tableau Desktop, connect live instead
to IRIS over ODBC or JDBC as the read-only login `bireader` (namespace `SC`) and pick the same two views.<!--TABLEAU-->

**[Sam's supplier calls on Tableau Public](https://public.tableau.com/app/profile/swift.bot.labs/viz/WarehouseMonday-Samssuppliercalls/Samssuppliercalls)**: *Whom to call* (suppliers ranked by the dashboard's call rule, with both percentages and the units and dollars on late trucks) and *Late shipments* (one row per shipment, days late against both dates). Click a supplier and the shipments narrow to it, so Sam sees whom to call and why before he picks up the phone.

![Tableau: Sam's supplier calls](docs/screenshots/bi-tableau.png)<!--/TABLEAU-->

**Check it without Tableau or JavaScript:** Tableau Public's own
[static image of the published dashboard](https://public.tableau.com/static/images/Wa/WarehouseMonday-Samssuppliercalls/Samssuppliercalls/1.png)
(a plain PNG it renders on its servers), and the packaged workbook as published, downloaded back from Tableau Public:
[`bi/tableau/Warehouse Monday - Sam's supplier calls.twbx`](bi/tableau/) (opens in the free Tableau Public or Tableau
Reader; it holds the workbook XML, the two CSV extracts above and Tableau's extract file, nothing else).

#### Apache Superset: the same report, open source (an extra, not a bonus claim)

Sam's supplier question in a BI tool outside SCO: **Apache Superset** (open source) reads SCO's data in IRIS over SQL
through a read-only login, and its dashboard *Sam's supplier calls* goes from a supplier to its late deliveries to whom
to call. It runs as an optional service next to the app: `docker compose --profile bi up -d --build`, then
http://localhost:8088 (user `admin`, password `admin`).

![Superset: Sam's supplier calls](docs/screenshots/bi-superset-dashboard.png)

- **The top row** has the two supplier KPIs over all deliveries, kept its promise **59.6%** and met our need **82.8%**,
  and the **23** trucks still on the road that are past the date the supplier promised (the "whom to call" count; the
  header dashboard also shows **27** past the date *we* asked for — [why the two differ](#how-we-count-late-trucks)).
  All of these are the Warehouse Monday dashboard's own numbers (the two KPIs are also what SCO's KPI API returns).
- **Whom to call** ranks every supplier by the dashboard's call rule. Golden Oven Bakery and Prairie Crunch Snacks come
  first ("Call now": both KPIs below SCO's warning threshold), with the units and dollars on their late trucks and the
  first date we needed them; then the suppliers to ask for dates they can keep.
- **Pick a supplier** in the filter bar: the KPIs, the bars (late against the promise and against our need) and the
  late-deliveries table narrow to that supplier, one row per shipment with its parts, value, promised, needed and
  arrival dates, days late against both dates, carrier and purchase order. The ranking stays whole, so Sam can
  compare before picking up the phone.

![Superset: Golden Oven Bakery picked](docs/screenshots/bi-superset-supplier.png)

How it is built:

- **Two SQL views in IRIS** that any BI tool can read (Power BI and Tableau too, over ODBC or JDBC):
  `CrunchCo_BI.SupplierShipment`, one row per shipment with `0/1` flags a tool can sum, and `CrunchCo_BI.WhomToCall`,
  one row per supplier, ranked. They use the same rules as the SCO KPIs and the dashboard (`CrunchCo.BI.Util`,
  `CrunchCo.BI.SQL`) and read `SC_Data` live.
- **A read-only login**, `bireader`: role `CrunchCoBIReader` can read the SC databases and `SELECT` the two views,
  nothing else. Over SQL it is refused on SCO's own tables, on any update and on our audit log, and over HTTP by our
  API and SCO's (unit and smoke tests). The Docker build creates it with the build argument `BI_PASSWORD` (default
  `bireader`; like any build argument it is visible in the image history). An IPM install creates it only when
  `BI_PASSWORD` is set, so an existing SCO instance gets no login with a known password.
- **`bi/`**: the official `apache/superset:6.1.0` image pinned by digest, with the InterSystems dialect
  `sqlalchemy-iris==0.19.1` and `intersystems-irispython==5.3.2` installed by hash. Superset has no IRIS support of its
  own, so `bi/` adds it in two small files. `iris_engine_spec.py` tells Superset's SQL parser that IRIS writes `SELECT TOP n`
  as T-SQL does, and gives it IRIS date functions. `iris_sa14.py` fits the dialect to the SQLAlchemy version in
  Superset and reads the IRIS version with `SELECT $ZVERSION`, because the dialect's own way needs the
  `%Native_ClassExecution` resource, which a read-only login must not have. It also fixes two dialect bugs: every
  connection went to `localhost` whatever host the URI named, and with a row limit `ORDER BY` was dropped, so a
  ranked table came back in any order. `bi/check_order.py` checks both fixes and fails with the unpatched code.
- **`bi/report/`** is the dashboard export (datasets, charts, dashboard; no password), imported each time the service
  starts, with the connection set from `BI_PASSWORD` and the IRIS host. `bi/build_report.py` builds it through
  Superset's REST API and exports it again.

`CrunchCo.Tests.BI` checks the views against the dashboard's own model (totals, every supplier's numbers, the ranking
with its units and dollars), and `tests/e2e/bi_dashboard_e2e.py` signs in to Superset in a real browser, compares the
KPIs and every row of *Whom to call* with the app's API, picks a supplier in the filter bar and checks that the charts
follow (34 checks, [recorded run](tests/e2e/bi-recorded-run.txt)).

### 9. Shortage outlook: open orders waiting on a truck

The dashboard's "4 items below minimum stock" entry answers *are we below a reorder line?* — a static threshold. The
shortage outlook answers the harder question a warehouse manager actually has on a Monday: **which real customer orders
will I fail, and which truck is each one waiting on?** It ties the inbound-late KPI to the demand it threatens, from live SCO data.

For every open store order (`orderStatus` in `Open`/`PartialShip`) it walks the demand down to parts
(`SalesOrderLine → BOM → part`), then allocates, part by part, in order of each order's committed ship date:
first the stock on hand that can still ship (not expired before the cutoff), then each inbound `SupplyShipment` by ETA.
An order that can't be filled from stock on hand is "waiting on a truck", and the outlook names the truck, its ETA and
whether it is already overdue. On the contest data:

| | Candy Canes (`PART001`) | Gingerbread Cookies (`PART004`) | Dark Chocolate Santas (`PART008`) |
|---|---|---|---|
| Shippable on hand | 70 | 303 | 380 |
| Open-order demand | 676 | 652 | 888 |
| Short by (from inbound) | 606 | 349 | 508 |
| Open orders waiting | 280 | 179 | 130 |
| First shelf runs short | Dec 9 | Dec 23 | Dec 22 |

Across the three, **362 open store orders — 782 baskets, $40,342, all 10 stores — can't ship from stock on hand**, and
the stock is on the water: of **110** inbound shipments in transit, **48** are already past their ETA, and **13** of
those carry one of the three short parts. The outlook ranks the SKUs by units short and the orders by committed ship
date, and for each order points at the specific truck it waits on.

A deliberate distinction the "below minimum" view misses: **Gingerbread House Kit (`PART005`) is below its reorder
minimum but is *not* in the outlook** — its open orders are covered by stock on hand. Being below a static minimum and
failing a real order are different things, and the outlook separates them.

#### Options: wait, reorder or rush

For each short SKU the outlook compares three ways to get the missing units, on the same allocation:

- **Wait** for the trucks on the road: nothing extra.
- **Reorder** the shortfall now from the supplier that keeps its promises best (Task 1 KPI), other than the late
  load's supplier; it arrives after that supplier's median order-to-arrival time over its delivered shipments.
- **Rush**: ask the late load's supplier to send the shortfall again in a hurry; it arrives after the time its
  fastest quarter of past orders took (25th percentile). The dataset has no freight cost (`shippingCost` is 0 on
  every supply shipment), so the rush premium is shown as a quote to get, not a number.

For each option: the date the stock is here, the extra money (units x the dataset's purchase price), and how many of
the waiting orders still ship by their committed date if the trucks past their ETA come tomorrow, and if they take
3 more days. The trucks on the road still come in every option; each order gets whichever stock is here first. The
recommendation is the option that keeps the most orders on time if the late trucks take 3 more days, then the one
that costs least. Each option also says how many more days the late trucks must slip before it beats waiting.
On the contest data, for Candy Canes:

| Option | Stock here | Extra spend | On time, late trucks tomorrow | On time, 3 more days | Beats waiting if they slip |
|---|---|---|---|---|---|
| Wait for the trucks on the road | on the road | $0 | 256 of 265 | 226 of 265 | - |
| Order 610 now from Cocoa Ridge Chocolatiers | Dec 17 | $1,525 | 256 of 265 | 226 of 265 | 6+ more days |
| Ask Harvest Hollow Nut Co. to rush 610 more | Dec 15 | $1,525 | 256 of 265 | 226 of 265 | 4+ more days |

15 of its 280 waiting orders are already past their committed ship date: late in every option.

So the answer is to spend nothing and chase the late supplier, with a trigger: Switch to "Ask Harvest Hollow Nut Co. to rush 610 more" if they slip 4 days or more. For Gingerbread
Cookies and Dark Chocolate Santas every waiting order ships on time in all three options, so the outlook says so
and spends nothing.

- **KPI / API:** `GET /crunchco/api/outlook` (`src/CrunchCo/API/Outlook.cls`) returns `summary` (the totals above),
  `skus` (each short part with its on-hand, demand, waiting orders, stores and inbound trucks with ETAs), and `orders`
  (the at-risk orders, each with its baskets, value, whether it waits on a late truck, and the short parts with the
  truck each waits on), and per SKU `options` (the list above, the recommendation and its reason, and `curve`: orders
  on time per option for 0 to 7 more days of delay). Same read-only guard as the rest of the API; the external BI reader is refused.
- **Dashboard:** a "Shortage outlook" panel renders the ranked SKUs, the options for each and the orders under the main screen.
- **Tests:** `CrunchCo.Tests.Outlook` pins the counts and the per-SKU on-hand/demand against plain SQL, checks that
  every at-risk order ties to a real in-transit shipment, and asserts the Gingerbread House Kit distinction. A positive
  control (ignore stock on hand in the allocation) makes those tests fail, as it should. `TestOptions` checks that
  extra stock never makes an order later than waiting, that the curve matches the table, that each break-even delay
  is exact (the option wins at that delay and not one day earlier), and a control: stock that arrives today puts every
  order that can still ship on time.

## Run it

### Docker (recommended)

**Requirements:** Docker with Compose (or Podman with podman-compose) on x86_64 or arm64 (both tested), about 6 GB of
free disk for the SCO Community image plus the app layer, 1.5 GB of RAM for the container, and free local ports 52773
and 1972. No sudo is needed beyond what your Docker setup itself needs. The first build pulls the image from
`containers.intersystems.com` (anonymous pull, no login).

```bash
docker compose up -d --build
docker compose logs -f crunchco         # wait for the IRIS startup to finish (the build already installed everything)
```

- Dashboard: http://localhost:52773/crunchco/index.html (superuser / SYS)
- SCO Management Portal: http://localhost:52773/csp/sys/%25CSP.Portal.Home.zen?$NAMESPACE=SC
- Ports are bound to `127.0.0.1` and the container is limited to 1.5 GB RAM. If 52773 or 1972 is already taken (another
  IRIS, say): `WEB_PORT=8890 SUPERSERVER_PORT=8891 docker compose up -d --build`, then use port 8890 in the URLs.

Try a warehouse task from the command line:

```bash
curl -u superuser:SYS http://localhost:52773/crunchco/api/lots/next/PART003          # which lot to pack
curl -u superuser:SYS http://localhost:52773/crunchco/api/lots/next/PART003?asOf=2029-01-01   # 404 NO_SHIPPABLE_LOT
curl -u superuser:SYS -X POST http://localhost:52773/crunchco/api/humidity/refresh?mode=live   # switch to live weather (mode=demo to switch back)
curl -u superuser:SYS http://localhost:52773/api/SC/scbi/v1/kpi/values/SupplierOnTimeDelivery?expandDimension=supplier
curl -u superuser:SYS -X POST -H 'Content-Type: application/json' -d '{"item":"PART008"}' \
     http://localhost:52773/crunchco/api/actions/draft-po                              # draft PO in SCO, re-checked first (section 6)
curl -u superuser:SYS -X POST -H 'Content-Type: application/json' -d '{"kpi":"LateSalesOrders"}' \
     http://localhost:52773/api/SC/scbi/v1/kpiissues
```

With Podman: `podman-compose up -d --build` works the same way.

The external BI report (section 8) is an optional profile. It adds an Apache Superset container (about 1 GB image,
1 GB RAM limit, port 8088 on `127.0.0.1`) that starts after the app and imports the dashboard each time it starts:

```bash
docker compose --profile bi up -d --build   # http://localhost:8088, admin / admin; BI_PORT, BI_ADMIN_PASSWORD, BI_PASSWORD to change
tests/e2e/run_bi.sh                          # the BI report checked in a real browser against the app's API
```

Superset reaches IRIS by the service name `crunchco`, which Docker Compose resolves, and so does Podman through
aardvark-dns. If `docker compose logs superset` says `IRIS not reachable`, your Podman has no aardvark-dns: start it
with the IRIS container's address, `BI_IRIS_HOST=$(podman inspect -f '{{range .NetworkSettings.Networks}}{{.IPAddress}}{{end}}' crunchco) podman-compose --profile bi up -d --force-recreate --no-deps superset`
(`--no-deps` leaves the IRIS container as it is).

<a name="online-demo"></a>
### Online demo

The live demo, **https://warehouse-monday.swiftbotlab.workers.dev**, runs this repository's clean Docker image and is
open without a sign-in. **The page arrives with the data already in it:** the gate fills the dashboard's KPI tiles,
"Do this first" (with what waiting costs), the late-truck reconciliation, the supplier table, humidity, stock, late
orders, revenue, integration health, a next-expiring-lot answer and the shortage outlook on the server, from the same
API the browser uses (`demo/snapshot.py`). So a link preview, a reader view or curl sees the numbers, not a sign-in
form or a "Loading" line. With JavaScript, the page then redraws from the live API (charts become SVG) and the
write-back buttons work; without it, they show, disabled, what they would write. Try it:

```bash
curl -s https://warehouse-monday.swiftbotlab.workers.dev/ | grep -o 'Ship [^<]*overdue store orders[^<]*'
```

How it is put on the internet is in [`demo/`](demo/), so you can check that nothing but the app is exposed:

- **The app container** starts from the clean image on every start (`demo/run_demo.sh`), which is also the data reset:
  a timer restarts it every 6 hours. Only its web port is published, on `127.0.0.1`; no superserver port. CPU, memory
  and process limits are set.
- **A limited IRIS user** `demo` (`demo/setup_demo_user.os`): it reads what the dashboard reads and can make the
  dashboard's two write-backs (close an SCO issue, draft a purchase order), through the role `CrunchCoWarehouseLead`
  and SCO's own business-user roles; the published default passwords are changed and `_SYSTEM` and `Admin` disabled.
- **An allowlist gate** (`demo/gate.py`, Python standard library only) in front of the container serves the page
  (rendered by `demo/snapshot.py`, every value escaped, reused for a minute and rebuilt after any write-back) and passes
  only the dashboard's two other static files and the app's ten REST routes, with fixed query parameters, small JSON bodies and per-
  visitor and global rate limits. The management portal, `/csp/*`, SCO's own REST APIs and every other path answer 404.
  It signs each API call in as `demo`, so the browser never holds a password.
- **A Cloudflare Worker** (`demo/worker/`) gives the stable URL and forwards to the gate through an outbound-only
  Cloudflare tunnel, adding a key that only the Worker holds; the tunnel address alone opens nothing.
- **Tests:** `demo/tests/snapshot_test.py` (offline: every API value escaped, with a control that stubs the escaping out
  and must fail; odd or missing data never brings the sign-in form back; only in-page links), `demo/tests/gate_test.py` (the page at `/`, `/crunchco/` and `/crunchco/index.html` carries the KPI tiles,
  "Do this first" and the shortage outlook and no sign-in form or "Loading" line, with a control: the plain app page
  straight from the container must fail the same checks; allowed and refused routes, refused login parameters, request framing, and a
  refused request can't smuggle a second one onto the connection, checked against a gate without the fix) and
  `demo/tests/browser_check.py` (the dashboard opens signed in, desktop and phone width, no console errors).

### IPM (into an existing SCO instance)

The app is an IPM module (`module.xml`). The SCO Community image ships without IPM, so on a fresh instance it takes
three setup lines first (skip the ones your instance already has), in a terminal (`iris session IRIS -U %SYS`):

```objectscript
// 1. install IPM (the official installer from the community registry)
set r=##class(%Net.HttpRequest).%New(),r.Server="pm.community.intersystems.com",r.SSLConfiguration="ISC.FeatureTracker.SSL.Config" do r.Get("/packages/zpm/latest/installer"),$system.OBJ.LoadStream(r.HttpResponse.Data,"c")
// 2. make it available in the SC namespace
zpm "enable -map -namespaces SC"
// 3. point the SC namespace at the community registry
zn "SC"
zpm "repo -r -n registry -url https://pm.community.intersystems.com/"
```

<!--IPM_INSTALL-->

From the community registry:

```objectscript
zpm "install crunchco-warehouse-monday"
```

<!--/IPM_INSTALL-->

From a clone:

```objectscript
zpm "load /path/to/warehouse-monday -v"
```

It compiles the `CrunchCo` package, copies `data/`, `kpi/` and `web/` to `<mgr>/crunchco/`, and runs the installer.
**Check it worked:** the command ends with `[SC|crunchco-warehouse-monday] Activate SUCCESS` and no `ERROR!` line after
it, `zpm "list"` shows `crunchco-warehouse-monday` with the version in `module.xml` (1.0.3), and
a GET of `/crunchco/api/health` on `<host>:<port>` with that login answers 200. (On a fresh Community image the
predefined passwords are expired; change them, or for a throwaway test instance run
`do ##class(Security.Users).UnExpireUserPasswords("*")` in `%SYS`, as the Docker build does.) The recorded run
(version 1.0.3 loaded with IPM from a clean clone into a fresh SCO container): [`tests/ipm-install-run.txt`](tests/ipm-install-run.txt).

Version 1.0.2 fixed an IPM-only failure: on a fresh instance, `zpm "install"` reported `Activate SUCCESS` and then
`ERROR! <COMMAND>LoadNewModule+170^%IPM.Utils.Module.1 *NoTransaction`, because SCO's predefined cube build inside the
installer ends the transaction IPM wraps the install in. The installer now puts the transaction level back after each
step (`CrunchCo.Setup.Installer.KeepTLevel`), and retries SCO's cube build when SCO's own task holds the cube lock. Version 1.0.3 adds the options in the shortage outlook (wait, reorder, rush) and the re-check before a draft purchase order is written.

### What the installer does

`do ##class(CrunchCo.Setup.Installer).Run("<appDir>")` is idempotent:

0. web apps `/crunchco` (static page) and `/crunchco/api` (REST, password login); the resource `CrunchCo_Actions` and
   role `CrunchCoWarehouseLead` for write-back; TLS config for Open-Meteo; enables Analytics on `/csp/sc` (it ships
   disabled, so IRIS BI returns 403)
1. downloads the contest dataset from the organisers' [setup repository](data/dataset/README.md) (pinned commit, each
   file checked against `SHA256SUMS`) and loads it into `SC_Data` (31k rows, about 1 s; the CSV headers don't match
   the SCO column names, so the loader maps them explicitly)
2. settings; 3. weather in the current mode (demo by default); 4. builds the 7 cubes and SCO's own cubes; 5. creates
   or updates the 8 KPIs through SCO's KPI API and reads each value back; 6. generates the KPI issues; 7. adds the
   humidity items to the SCO production; 8. imports the IRIS BI pivots and dashboard, and creates the read-only SQL
   login `bireader` for external BI tools (section 8)

## One-command PoC

A sceptic who doesn't want to click through the dashboard can watch the core loop — **decide, re-check, write a
purchase order into SCO, prove it persisted** — in one command against the running container:

```bash
./scripts/poc.sh                     # BASE defaults to http://localhost:52773, superuser / SYS
```

It reads the dashboard API and the re-check of each item below minimum stock, shows that the server refuses a PO the
trucks already cover and a confirmation with an out-of-date quantity (both write nothing), POSTs the one proposed
purchase order into SCO through SCO's own API, proves it persisted (the write-back audit trail, and a second identical
POST that comes back `alreadyDrafted`), then closes the humidity SCO issue. It is idempotent (safe to re-run) and exits
non-zero if any step fails. Expected output (shortened):

```
== 1. DECIDE - the top of 'Do this first' and the draft PO the dashboard proposes ==
Do this first (top 3):
  1. [orders] Ship 93 overdue store orders ($8,673)
  2. [humidity] Damp air at the docks Sat Dec 12 10:00 to Sun Dec 13 10:00 (est. 77% RH)
  3. [stock] 4 items below minimum stock, worst: Candy Canes (12 ct)
  Candy Canes (12 ct): covered  Re-checked live: 70 on the shelf + 1,368 on trucks due by Dec 21 - 676 owed to open orders = 762 by Dec 21 (...), not below the minimum of 700: no PO needed unless those trucks slip.
  ...
  Dark Chocolate Santas: short  Re-checked live: 380 on the shelf + 770 on trucks due by Dec 21 - 888 owed to open orders = 262 by Dec 21 (...), below the minimum of 620: still short by 358.
Proposed draft PO for Dark Chocolate Santas (PART008):
  quantity 360  from Cocoa Ridge Chocolatiers (keeps 67% of promises)
  requested delivery 2026-12-21  value $1170
== 2. RE-CHECK - the server checks stock, open orders and truck ETAs again before it writes ==
  PART001 -> HTTP 409 COVERED_BY_INBOUND: Re-checked live: ... no PO needed unless those trucks slip. Nothing was written.
  PART008 confirmed at 350 -> HTTP 409 STALE_PROPOSAL: Stock or trucks changed since you looked: the order is now 360, not 350. Nothing was written; confirm the new quantity.
== 3. WRITE - POST the draft purchase order into SCO (confirmed quantity 360) ==
HTTP 201  result=drafted  purchaseOrder=CC-DRAFT-PART008-20261211
  stored: CC-DRAFT-PART008-20261211 | Draft | Cocoa Ridge Chocolatiers | $1170 | via ...PurchaseOrderApiImpl.CreatePurchaseOrder + ...CreatePurchaseOrderLine
== 4. VERIFY - it persisted in SCO (two independent reads) ==
  audit: ...  SuperUser  draftPurchaseOrder  done  http 201  CC-DRAFT-PART008-20261211 Cocoa Ridge Chocolatiers
  re-POST -> result=alreadyDrafted (SCO already holds CC-DRAFT-PART008-20261211; not a fresh insert) - PERSISTED
== 5. CLOSE - the humidity SCO issue (second write-back) ==
  open humidity issue: HUM-LOC-WARE-001-DEMO-20261212100000
  result=closed  issue status now: closed  (via ...IssueApiImpl.CloseIssue)

PoC PASSED - decided from the dashboard, wrote a purchase order into SCO (CC-DRAFT-PART008-20261211), confirmed it persisted, and closed the humidity issue. As of 2026-12-11.
```

## Tests

**Recorded clean-clone run of the judged code:** [`tests/clean-install-run.txt`](tests/clean-install-run.txt): a fresh
clone, `podman build --no-cache`, then the smoke test, the unit tests, the README-numbers check with its planted control,
the browser write-back test and the PoC, each with its exit code. The IPM route from a fresh SCO container:
[`tests/ipm-install-run.txt`](tests/ipm-install-run.txt).

```bash
# unit tests (%UnitTest): 547 assertions, exit code 0 only if all pass (a failed fixture or a test class with no
# assertion counts as a failure too)
docker compose exec crunchco iris session IRIS -U SC '##class(CrunchCo.Tests.Run).Main()'
# HTTP smoke test of the running container (32 checks; the write-back checks are all refused requests, so it changes nothing)
scripts/smoke.sh
# every number in DETAILS.md's data sections (top to "Run it"), re-derived from the running container through the
# dashboard API, SCO's KPI API and plain SQL; a planted wrong number must make it fail (exit 1)
python3 tests/readme_numbers.py http://127.0.0.1:52773 --readme DETAILS.md && ! python3 tests/readme_numbers.py http://127.0.0.1:52773 --readme DETAILS.md --plant
# browser end-to-end test of the write-back path (Playwright): clicks "Done: close the SCO issue" and "Draft PO"
# (and checks the re-check refusals),
# checks SCO through its own data API and the audit log, then puts SCO back as it was
tests/e2e/run.sh http://127.0.0.1:52773
# browser end-to-end test of the external BI report (Superset, `--profile bi`): its numbers against the app's API
tests/e2e/run_bi.sh http://127.0.0.1:8088 http://127.0.0.1:52773
# clean install time (podman, nothing cached; DIR must not exist yet)
scripts/measure_install.sh --empty-store DIR
# screenshots (Playwright): python tests/screenshots.py http://127.0.0.1:52773 docs/screenshots
```

- `CrunchCo.Tests.Lots` uses its own fixture item: expired, too-soon, on-the-cutoff-day, empty, other-site and later
  lots. It checks the pick order, the skip counts, every error code, and a control: with `minDays=0` the too-soon lot
  is picked, which shows that the 3-week rule is what excludes it.
- `CrunchCo.Tests.Humidity` checks dew point to dock RH, parsing and size or format rejection of payloads, spell
  detection (with a control: `minHours=2` finds the 2-hour spell that the 3-hour rule leaves out), and the SCO issue
  life cycle: create, update without duplicates, close when the spell leaves the forecast, reopen, and stay open once started.
  It also checks that demo and live readings stay apart, that a switch closes the other mode's issues, and that duplicate
  hours are counted once (control: with that guard removed, the test fails).
- `CrunchCo.Tests.Integration` checks error signatures (numbers, ids and quoted values merge; different errors stay apart)
  and that 3 errors of one type in the last 24 h become one group of 3 in the API, the cube and the KPI, while info lines
  and older errors are left out.
- `CrunchCo.Tests.Suppliers` pins both supplier KPIs through SCO's KPI API (994 and 1,381 of 1,667; per supplier, e.g.
  Golden Oven Bakery 165 and 186 of 292; carrier and week bases add up to 1,667), cross-checks them in plain SQL, tests
  the promise and need rules on edge cases, and checks the supplier call list. Control: with the old requested-date
  condition planted in `SupplierOnTimeDelivery`, 13 assertions fail.
- `CrunchCo.Tests.Cost` checks what waiting costs: the arithmetic by hand, then all nine entries on the contest data
  (section 7).
- `CrunchCo.Tests.Suppliers` also pins the late-truck reconciliation (`TestLateTrucksReconcile`): 27 past our need
  date, 23 past the supplier's promise, 19 both, cross-checked against the SCO cube and two SQL counts (section:
  [How we count late trucks](#how-we-count-late-trucks)).
- `CrunchCo.Tests.Outlook` checks the shortage outlook (section 9): the headline counts and each short SKU's on-hand
  and demand against plain SQL, that every at-risk order ties to a shipment that really is in transit, and that
  Gingerbread House Kit (below its reorder minimum but covered by stock on hand) is *not* listed. Control: ignore stock
  on hand in the allocation and the counts and first-short date are wrong, so the tests fail.
- `CrunchCo.Tests.WriteBack` uses its own SCO issue and its own part (below minimum, bought before from two suppliers):
  every refusal code, a close at the 400-character note limit, a repeat that answers `alreadyClosed` without changing the
  note, the draft quantity and supplier choice (control: without the better supplier's history, the other one is chosen),
  the re-check (a truck due tomorrow that fills the gap: `COVERED_BY_INBOUND`, nothing written; control: the same truck
  past its ETA is not counted), a stale confirmed quantity (`STALE_PROPOSAL`, nothing written), the draft PO and line in
  `SC_Data`, and a repeat that answers `alreadyDrafted`. `CrunchCo.Tests.Humidity` also checks
  that a spell closed by a person stays closed on the next refresh.
- `tests/e2e/writeback_e2e.py` drives the dashboard in a real browser: it signs in, checks that a part the trucks
  already cover shows "No PO needed" and no button (and that the API refuses it, and a stale quantity, writing
  nothing), clicks both write-back buttons,
  checks the confirm panels and the messages, then reads SCO's own data API: the issue is closed with Sam's note and
  user name, and the purchase order and its line are a Draft. The audit log must have both writes, and a repeat must
  change nothing. Then it deletes the draft and reopens the issue, which must read back field by field as before.
  Controls: a close that answers "closed" without calling SCO fails the test, and so does one that also fakes a
  perfect reply. Recorded run: `tests/e2e/recorded-run.txt`.
- `CrunchCo.Tests.BI` checks the SQL views for external BI tools against the dashboard's model: the totals, each
  supplier's counts and percentages, the call rule, and the *Whom to call* ranking with the units and dollars of each
  "Call" entry and of the "Ask" group. It also checks that `bireader` may `SELECT` the two views and nothing else
  (on an IPM install without `BI_PASSWORD` it checks that there is no such login). Controls: with the "Ask" score
  raised above "Call now" and negative days late allowed, 9 assertions fail; with `SELECT` granted on a SCO table,
  the reader test fails.
- `tests/e2e/bi_dashboard_e2e.py` checks the Superset dashboard in a real browser against `/crunchco/api/monday`, which
  is computed by other code than the views. Controls: a "kept its promise" metric that also counts trucks still on the
  road fails it, and so does the unpatched dialect (ranking out of order). `bi/check_order.py` (run inside the BI
  container) checks both dialect fixes. Recorded run: `tests/e2e/bi-recorded-run.txt`.

## What it does not do

**It does not rank by money.** *Do this first* orders its entries by a fixed score for each kind of entry
(`CrunchCo.API.Monday`, `Actions`): overdue store orders, the damp-air alert, stock below minimum, supplier calls,
expired stock, then stock that expires before Jan 1. So "61,189 units ($317,034) expire before Jan 1 and can't ship"
sits 8th, below "Ship 93 overdue store orders ($8,673)", although it is the bigger number. Part of that is deliberate:
the $317,034 is the purchase cost of stock that can no longer reach a store basket whatever Sam does this morning, while
the entries above it change what happens today. But that entry also loses money every day it waits: wait a week and
20,531 units ($91,646) expire before anyone can sell or donate them. A ranking by the cost of waiting would put it
higher. That is a gap in the judged code; the "If it waits" figures under every entry are there so Sam can see it.

Here is the same list sorted by those dollar figures, with the expired stock left at the end because that money is already
lost. The order was worked out for this document; the app does not do it.

| By dollars | On screen | Entry | Dollars | What the figure is |
|---|---|---|---|---|
| 1 | 2 | Damp air at the docks | $231,271 | all cookie and candy stock at purchase cost, an upper bound |
| 2 | 8 | Stock that expires before it can ship | $91,646 | lost if it waits a week |
| 3 | 6 | Ask four suppliers for dates they can keep | $41,745 | goods on their late trucks |
| 4 | 5 | Call Prairie Crunch Snacks | $15,563 | goods on its late trucks |
| 5 | 4 | Call Golden Oven Bakery | $9,685 | goods on its late trucks |
| 6 | 1 | Overdue store orders | $8,673 | value of the orders |
| 7 | 3 | Items below minimum stock | $8,229 | basket sales lost per day, if the overdue trucks don't arrive |
| 8 | 9 | Warn stores about late deliveries | $7,369 | value of the orders |
| not ranked | 7 | Pull expired stock | $24,601 | already lost, so waiting adds nothing |

Sorting by dollars moves the expiring stock up to second place. But the figures are not all of the same kind: one is an
upper bound and one is per day. The overdue orders also drop to sixth, although stores are already waiting for them.

**It does not use SCO's Scenario Analysis or Workflow, by choice.** A purchase order is checked against the state of
the shelf, the store orders and the trucks at the moment it is written, not against a plan saved earlier. So the wait,
reorder or rush comparison runs inside the app on SCO's live tables: for each short SKU it fills the open store orders in ship-date order, takes each supplier's lead time
from its own delivered shipments in SCO (the median, and the fastest quarter for a rush), and finds the slip at which
each option starts to beat waiting. It does this on every page load, and the server repeats the stock check right before
it writes a purchase order, which is where the two HTTP 409 refusals come from; a saved scenario is a snapshot that a truck or a store order can
overtake. The trade-off: the options are not saved
as SCO scenarios, so a planner can't reopen them in SCO's own screens, and decisions go in as SCO records (a draft
purchase order, a closed issue) rather than as Workflow tasks.

## Bonus table

Bonus claims for the contest, in the organisers' template (Bonus Title | Proof | Added).

| Bonus Title | Proof | Added |
|-------------|-------|-------|
| Build your own dataset (3) | New table `CrunchCo_Data.HumidityReading`; the contest data has no humidity table or column. The install fills it with 168 hourly readings for the warehouse from [`open-meteo-harrisburg-dec2020-replay.json`](data/weather/open-meteo-harrisburg-dec2020-replay.json) ([how we made it](data/weather/README.md)): real weather of 8-14 December 2020, chosen from nine Decembers and re-dated to the contest week. We add the column `dockRH`, our estimate of the humidity that this air reaches at the dock. **The app runs on it:** 25 hours in a row reach the 65% limit, which opens SCO issue `HUM-LOC-WARE-001-DEMO-20261212100000`, the damp-air entry on Sam's screen. The dock humidity KPI reads it through the cube `CrunchCoHumidity`. **Check:** `SELECT readingTime, dewPointC, dockRH FROM CrunchCo_Data.HumidityReading`, or `humidity.hours` in the live demo's [`/crunchco/api/monday`](https://warehouse-monday.swiftbotlab.workers.dev/crunchco/api/monday) (the three days on Sam's chart) | + |
| Embedded Python (3) | `CrunchCo.Humidity.Analyzer` (Open-Meteo parsing, dock RH from the dew point, damp spells), `CrunchCo.Setup.Loader` (dataset loader), `CrunchCo.BI.Util.ErrorSignature` (error grouping) | + |
| Docker container usage (2) | `Dockerfile` and `docker-compose.yml` on the SCO Community image 2026.1-1.7.3; launch and warehouse-task commands in [Run it](#run-it) | + |
| IPM package deployment (2) | `module.xml`; install command and how to check it in [IPM](#ipm-into-an-existing-sco-instance) | + |
| Implement an InterSystems Community Idea (4) | [DPI-I-772](https://ideas.intersystems.com/ideas/DPI-I-772), production error stats: see [section 5](#5-community-idea-production-error-stats-dpi-i-772) | + |
| Find a bug in SCO (up to 3) | <!--BUGS-->Two new reproducible bugs filed on Dec 19: [#107](https://github.com/intersystems-community/sco-bug-reports/issues/107) (order line uids rewritten on POST, then deleted by PUT) and [#108](https://github.com/intersystems-community/sco-bug-reports/issues/108) (closeissue saves a non-string comment as an object reference). See [Bugs we hit in SCO](#bugs-we-hit-in-sco)<!--/BUGS--> | <!--BUGS_ADDED-->+<!--/BUGS_ADDED--> |
| Video, 5 min or less (3) | <!--VIDEO-->[Sam's Monday morning, 4:38](https://youtu.be/6pKJ4oFXNQc)<!--/VIDEO--> | <!--VIDEO_ADDED-->+<!--/VIDEO_ADDED--> |
| First article on Developer Community (2) | <!--ARTICLE-->[Five things I learned building on Supply Chain Orchestrator's KPI and Issue APIs](https://community.intersystems.com/post/five-things-i-learned-building-supply-chain-orchestrators-kpi-and-issue-apis)<!--/ARTICLE--> | <!--ARTICLE_ADDED-->+<!--/ARTICLE_ADDED--> |
| Online demo (2) | <!--DEMO-->https://warehouse-monday.swiftbotlab.workers.dev (no sign-in, and the data is in the page itself, so it shows without JavaScript too; the API calls run as a limited demo user; write-backs are real SCO writes; data resets every 6 hours; how it is hosted: [Online demo](#online-demo))<!--/DEMO--> | <!--DEMO_ADDED-->+<!--/DEMO_ADDED--> |
| Complete the survey (1) | <!--SURVEY-->Completed on Dec 19, 2026 ([confirmation](docs/survey-submitted.png))<!--/SURVEY--> | <!--SURVEY_ADDED-->+<!--/SURVEY_ADDED--> |
| Business Intelligence visualization (3) | <!--BI-->Tableau report on SCO's data in IRIS: [Sam's supplier calls on Tableau Public](https://public.tableau.com/app/profile/swift.bot.labs/viz/WarehouseMonday-Samssuppliercalls/Samssuppliercalls), built from the two IRIS views (`scripts/tableau-extract.sh`; live over ODBC/JDBC with Tableau Desktop); pick a supplier, review its late shipments against both dates, decide whom to call ([Tableau](#tableau-sams-supplier-calls)). No-JavaScript proof: Tableau Public's [static image](https://public.tableau.com/static/images/Wa/WarehouseMonday-Samssuppliercalls/Samssuppliercalls/1.png) and the published workbook in [`bi/tableau/`](bi/tableau/). Also, not claimed, an Apache Superset report on the same views ([section 8](#8-external-bi-tableau-and-apache-superset-on-scos-data))<br>![Tableau Public: Sam's supplier calls](docs/screenshots/bi-tableau.png)<!--/BI--> | <!--BI_ADDED-->+<!--/BI_ADDED--> |
| Second article on Developer Community (1) | Spanish translation of the first article: [Cinco cosas que aprendí construyendo sobre las API de KPI e Issues de Supply Chain Orchestrator](https://es.community.intersystems.com/post/cinco-cosas-que-aprend%C3%AD-construyendo-sobre-las-api-de-kpi-e-issues-de-supply-chain) | + |

## Bugs we hit in SCO

**New, filed by us (#107 and #108 on 2026-12-19, claimed in the bonus table; #119 on 2026-12-21, after the code freeze, about SCO itself, listed here but not claimed):** each has curl steps, observed and expected results, a working control next to it,
and the closest existing issues with why it differs.
- [#107](https://github.com/intersystems-community/sco-bug-reports/issues/107) Data API: `POST /purchaseorders` (also
  `/salesorders`, `/supplyshipments`) replaces each line's `uid` with `<order uid>-<lineNumber>`; a PUT of the same body
  then deletes that line and creates a new one, so a supply shipment that points at the first uid dangles.
- [#108](https://github.com/intersystems-community/sco-bug-reports/issues/108) Issues API: `closeissue` with a non-string
  `comment` answers "Successfully closed issue" and stores an object reference such as `6354@%Library.DynamicObject` as
  the resolution note.
- [#119](https://github.com/intersystems-community/sco-bug-reports/issues/119) KPI definitions API: a `kpiDimensions`
  entry whose `cubeDimension` is not in the cube is saved with 200; `expandDimension` on it then answers 500 (percentage
  KPI) or one empty row of 0 (raw), and `kpiFilter` on it answers 500.

None repeats an earlier report. For #107 the closest are #50 (POST drops fields it does not know), #51 (a supply
shipment PUT requires `lineItems`) and #53 (a PUT to a uid in another letter case rewrites the order's uid); #107 is about
a documented field, each line's `uid`, being replaced on POST while the order uid is kept. For #108 the closest are #45
(a comment over 512 characters leaves the issue open) and #63 (length checks on create); #108 is about the comment's
type, and the issue is closed with a corrupt note. For #119 the closest are #66 (a KPI whose cube does not exist), #28
(an undeclared dimension name is ignored) and #35 (a `kpiMeasure` in MDX form); #119 is a declared dimension that points
at a cube level that does not exist. Its note on a misspelt member in `kpiConditions` giving 0 overlaps the case already
reported, listed below as not claimed.

**Hit while building, already reported by others (not claimed):**

Each was reproduced on `supplychainorchestrator-community:2026.1-1.7.3`. Steps to reproduce, observed and expected
results are in [docs/SCO-BUGS.md](docs/SCO-BUGS.md). All three had already been reported in
[sco-bug-reports](https://github.com/intersystems-community/sco-bug-reports/issues) by other participants, so we do not
claim them for the bonus; the workarounds are built into the installer.

1. **An issue KPI with a description over 128 characters silently creates 0 issues.** KPI descriptions may be 512
   characters, `SC.Data.Issue.description` is 128, every issue save fails, and `POST /kpiissues` still answers 200 with
   `newIssue: 0`. Control: the same KPI with a short description creates all issues (110 of 110).
2. **`kpiMeasure` in MDX form (`[Measures].[x]`) is accepted, then double-wrapped**, and a KPI whose MDX fails returns
   HTTP 500 `<INVALID OREF>` instead of the MDX error. A condition with a non-existent member silently gives 0.
3. **IRIS BI returns 403 in the SC namespace** because `/csp/sc` ships with Analytics disabled.

## Project layout

```
src/CrunchCo/API        REST dispatch, FEFO lots, Monday summary, what waiting costs, write-back actions, errors
src/CrunchCo/Data       audit log of write-back requests
src/CrunchCo/BI         7 cubes, helper functions, SQL views for external BI tools, IRIS BI pivots and dashboard
src/CrunchCo/Humidity   production items, Embedded Python analyzer, issue sync, pipeline
src/CrunchCo/Setup      installer, dataset loader, demo helpers
src/CrunchCo/Tests      %UnitTest classes and runner
kpi/                    SCO KPI definitions (JSON, as sent to the KPI API)
data/                   contest dataset checksums + fetch notes, and our weather datasets
web/                    the dashboard (HTML, CSS, JS)
bi/                     optional Apache Superset service: IRIS dialect fixes, dashboard export, its builder
tests/e2e/              browser end-to-end tests (write-back, external BI)
```

## Credits and licenses

- Author: Swift Bot Labs (solo entry), Developer Community profile https://community.intersystems.com/user/swiftbot-labs
- Code: MIT, see `LICENSE`.
- Dataset: the contest dataset by InterSystems (MIT, see `data/dataset/LICENSE-dataset`), downloaded at install time.
- Weather data: [Open-Meteo.com](https://open-meteo.com/), CC BY 4.0 (forecast API and Historical Weather API, which is
  based on ERA5 reanalysis from the Copernicus Climate Change Service).
- External BI: [Apache Superset](https://superset.apache.org/) (Apache License 2.0; the official image with the
  files in `bi/` added), [sqlalchemy-iris](https://pypi.org/project/sqlalchemy-iris/) (MIT) and InterSystems'
  `intersystems-irispython` driver (InterSystems licence), all pinned.
- `superuser` / `SYS` are the community image's local demo credentials, and `admin` / `admin` and `bireader` / `bireader`
  are the BI service's (local ports only). Change them before exposing the containers anywhere.
