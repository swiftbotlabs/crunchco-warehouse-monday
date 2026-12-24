# Warehouse Monday: CrunchCo on InterSystems Supply Chain Orchestrator

**TL;DR.** One screen that tells Sam, the CrunchCo warehouse manager, what to do first on a Monday morning in December
(today is **Friday 11 December 2026** in the contest data; the demo clock is 07:00 that morning), and what waiting costs.
Before it writes a purchase order into SCO, the server counts the shelf, the open store orders and the trucks due in
time, and refuses an order the trucks already cover or whose numbers moved since Sam looked (HTTP 409, nothing written);
the one order still needed goes in through SCO's own purchase order API and is read back, and "Done" closes the SCO issue
with Sam's note. It is built on InterSystems Supply Chain Orchestrator (SCO) and covers all four contest tasks.

![Warehouse Monday, first screen](docs/screenshots/dashboard-first-screen.png)

**Try it live, no sign-in:** https://warehouse-monday.swiftbotlab.workers.dev (shared sandbox, data resets every 6 hours)

**Demo video:** <!--VIDEO_TLDR-->[Sam's Monday morning, 4:38](https://youtu.be/6pKJ4oFXNQc)<!--/VIDEO_TLDR--> · **On Open Exchange:** [Warehouse Monday](https://openexchange.intersystems.com/package/Warehouse-Monday-2)

**Open Exchange moderator review, 23 Dec 2026:** documentation "Excellent", possibility to start "Seamless", functionality "Fully Functional: All described features work as intended". The [listing](https://openexchange.intersystems.com/package/Warehouse-Monday-2) shows the result, "Works"; the full report is in its Reports tab, which only the author and Open Exchange staff can open.

## The app in one minute

Four steps on the live demo, no install and no sign-in. The first two write nothing.

**1. It refuses a purchase order the trucks already cover.**

```bash
curl -s -X POST -H 'Content-Type: application/json' -d '{"item":"PART001"}' https://warehouse-monday.swiftbotlab.workers.dev/crunchco/api/actions/draft-po
# HTTP 409 {"error":{"code":"COVERED_BY_INBOUND","message":"Re-checked live: 70 on the shelf + 1,368 on trucks due by Dec 21
#   - 676 owed to open orders = 762 by Dec 21 (1,842 if the 1,080 on trucks past their ETA come too), not below the minimum
#   of 700: no PO needed unless those trucks slip. Nothing was written.", ...}}
```

**2. It refuses a quantity that is out of date.**

```bash
curl -s -X POST -H 'Content-Type: application/json' -d '{"item":"PART008","expectQuantity":350}' https://warehouse-monday.swiftbotlab.workers.dev/crunchco/api/actions/draft-po
# HTTP 409 {"error":{"code":"STALE_PROPOSAL","message":"Stock or trucks changed since you looked: the order is now 360,
#   not 350. Nothing was written; confirm the new quantity.", ...}}
```

**3. It writes the one order that is needed, and reads it back.** Open the [demo](https://warehouse-monday.swiftbotlab.workers.dev),
click the **Draft PO** button for Dark Chocolate Santas and confirm. The page answers with the order as SCO now
holds it: `CC-DRAFT-PART008-20261211 (Draft)`.

**4. It closes the SCO issue.** Click **Done: close the SCO issue** on the damp-air entry and confirm. Then read the log of
all four steps:

```bash
curl -s https://warehouse-monday.swiftbotlab.workers.dev/crunchco/api/actions/log
```

Visitors share the demo until its next reset. If an earlier visitor has already drafted the order, the second call
answers `alreadyDrafted` and the page shows the order as already in SCO. If they closed the issue, the damp-air entry is
gone. The log lists both writes either way, and [this GIF](docs/screenshots/sco-writeback.gif) shows both records in SCO's own tables.

## What Sam sees first

**The top of Sam's screen this morning** (the first entries of *Do this first*, word for word):

1. **Ship 93 overdue store orders ($8,673).** They missed the ship date we committed to; the lot API says which lot to pack for each.
2. **Damp air at the docks Sat Dec 12 10:00 to Sun Dec 13 10:00 (est. 77% RH).** Keep the dock doors shut and move cookies and candy canes away from them; the alert is an SCO Issue that Sam closes with one click and a note.
3. **4 items below minimum stock, worst: Candy Canes (12 ct).** After the server's re-check the entry reads "No PO needed" for three of them and offers one order: **Draft PO: 360 x Dark Chocolate Santas**.
4. **Call Golden Oven Bakery: kept 56.5% of its delivery promises, and only 63.7% came by the date we needed.**
5. **Call Prairie Crunch Snacks: kept 57.3% of its delivery promises, and only 59.6% came by the date we needed.**

The list is ordered by a fixed score for each kind of entry, not by money. Under every entry, *If it waits* gives what
waiting costs (units, dollars and a deadline); *What it does not do*, below, says where that ordering falls short.

## Install

```bash
git clone https://github.com/swiftbotlabs/crunchco-warehouse-monday.git warehouse-monday && cd warehouse-monday
docker compose up -d --build        # 4 min 31 s on a clean machine (measured, below): SCO + data + cubes + KPIs + issues
open http://localhost:52773/crunchco/index.html      # sign in: superuser / SYS (local demo only)
./scripts/poc.sh                    # decide, re-check, refuse a covered PO, write one, read it back from SCO
```

**Already running SCO?** Install it from the community package registry (IPM, version 1.0.3) in the SC namespace:
`zpm "install crunchco-warehouse-monday"` (full steps for a fresh SCO: *IPM* in DETAILS.md).

**Everything else** (how each part works, the review questions, every reviewer objection with its evidence, the tests,
the bugs) is in the full write-up, [DETAILS.md](DETAILS.md). Every number in this README is copied from there or from the
app's own screen, and `tests/readme_numbers.py --readme DETAILS.md` re-derives the write-up's numbers from the running app.

## It refuses the purchase orders a threshold dashboard would place

A threshold dashboard sees four items below their minimum and reorders all four. Warehouse Monday counts the trucks due
in time and the stock already owed to open store orders first, and the server enforces it: a PO the trucks already cover
gets `409 COVERED_BY_INBOUND`, a confirmed quantity that no longer matches the live data gets `409 STALE_PROPOSAL`, and
nothing is written in either case. The one order still needed goes into SCO through SCO's own purchase order API and is
read back.

*The app in one minute*, above, shows both refusals on the live demo.

On your own copy, `./scripts/poc.sh` runs the whole loop (decide, both refusals, write the purchase order into SCO, read
it back, close the humidity issue) and exits non-zero if any step fails (expected output: *One-command PoC* in DETAILS.md).
Unit tests: `CrunchCo.Tests.WriteBack:TestRecheckCovered`, `CrunchCo.Tests.Outlook:TestOptions`.

## What it uses inside SCO

Sam's decisions land as SCO records that SCO's own APIs and tables show, not in a side database:

| SCO feature | How Warehouse Monday uses it | Code |
|---|---|---|
| Business KPIs and the KPI API | Eight KPI definitions created through SCO's KPI API at install (both supplier on-time KPIs, late inbound, damp risk, expiring stock, late orders, revenue, integration errors); the dashboard tiles read their values through the same API | `kpi/*.json`, `CrunchCo.Setup.Installer`, `CrunchCo.API.Monday` |
| Issues | Damp spells become SCO issues next to the KPI issues; "Done" closes one through `IssueApiImpl.CloseIssue` with Sam's note | `CrunchCo.Humidity.Issues`, `CrunchCo.API.Actions` |
| Purchase order data API | The draft PO and its line go in through `PurchaseOrderApiImpl.CreatePurchaseOrder` and `PurchaseOrderLineApiImpl.CreatePurchaseOrderLine`, then are read back; if the line fails, the header is removed | `CrunchCo.API.Actions` |
| Data Integration production | Weather service, process and HTTP operation added to SCO's own `SC.Core.BP.SCDefaultProduction` | `CrunchCo.Humidity.*` |
| SCO data model | The re-check and the shortage outlook read SCO's sales orders, BOM, demand plan, inventory and supply shipment ETAs directly | `CrunchCo.API.Outlook`, `CrunchCo.API.Cost`, `CrunchCo.API.Lots` |
| Cubes and IRIS BI | SCO's cube build task, cubes of ours on SCO's tables, an IRIS BI dashboard, and SQL views for Tableau | `CrunchCo.BI.*`, `bi/` |

![The draft PO and the closed issue, in SCO's own tables](docs/screenshots/sco-writeback.gif)

The Community image serves SCO through its APIs, without SCO's web screens, so the GIF shows the same records in the
IRIS Management Portal: the draft purchase order and its line in `SC_Data.PurchaseOrder` and `SC_Data.PurchaseOrderLine`,
and the damp-air issue in `SC_Data.Issue`, closed with Sam's note.

## What it does not do

**It does not rank by money.** *Do this first* orders its entries by a fixed score for each kind of entry
(`CrunchCo.API.Monday`, `Actions`): overdue store orders, the damp-air alert, stock below minimum, supplier calls,
expired stock, then stock that expires before Jan 1. So "61,189 units ($317,034) expire before Jan 1 and can't ship"
sits 8th, below "Ship 93 overdue store orders ($8,673)", although it is the bigger number. Part of that is deliberate:
the $317,034 is the purchase cost of stock that can no longer reach a store basket whatever Sam does this morning, while
the entries above it change what happens today. But that entry also loses money every day it waits: wait a week and
20,531 units ($91,646) expire before anyone can sell or donate them. A ranking by the cost of waiting would put it
higher. That is a gap in the judged code; the "If it waits" figures under every entry are there so Sam can see it.

Here is the same list sorted by those dollar figures. The order below was worked out for this README; the app does not do it.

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
| 9 | 7 | Pull expired stock | $24,601 | already lost, so waiting adds nothing |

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

## The four contest tasks

| # | Task | What it does | Details |
|---|------|--------------|---------|
| 1 | Supplier on-time KPI | Two SCO Business KPIs by supplier, carrier and week: *kept its promise* (the supplier's committed date) and *met our need* (our requested date) | *Supplier on-time delivery* in DETAILS.md |
| 2 | Next-expiring lot API | `GET /crunchco/api/lots/next/{item}`: the in-stock lot that expires next, skipping expired lots and lots too close to ship | *Next-expiring lot REST API* in DETAILS.md |
| 3 | Humidity alerts | Weather through SCO's production; damp spells at the dock become SCO issues | *Humidity alerts* in DETAILS.md |
| 4 | Warehouse dashboard | One screen: SCO KPIs, a ranked *Do this first* with what waiting costs, write-backs into SCO, the shortage outlook | *Dashboard* in DETAILS.md |

**Numbers that look like they disagree, and don't:** below the minimum vs still short once the trucks are counted; will
the open orders ship vs will the shelf stay at its minimum; SCO's demand plan vs the orders already booked. The
arithmetic for each pair is in DETAILS.md, *Three pairs of numbers that look like they disagree*. The live demo runs the
judged code; DETAILS.md, *The demo runs the judged code*, says how we know.

## Tests

```bash
docker compose exec crunchco iris session IRIS -U SC '##class(CrunchCo.Tests.Run).Main()'   # unit tests (%UnitTest)
scripts/smoke.sh                                                                                # HTTP smoke test
python3 tests/readme_numbers.py http://127.0.0.1:52773 --readme DETAILS.md                     # every number, re-derived
tests/e2e/run.sh http://127.0.0.1:52773                                                         # browser test of the write-backs
```

Recorded clean-clone run of the judged code: [`tests/clean-install-run.txt`](tests/clean-install-run.txt); the IPM route
from a fresh SCO container: [`tests/ipm-install-run.txt`](tests/ipm-install-run.txt). More in DETAILS.md, *Tests*.

## Bonus table

Bonus claims for the contest, in the organisers' template (Bonus Title | Proof | Added).

| Bonus Title | Proof | Added |
|-------------|-------|-------|
| Build your own dataset (3) | New table `CrunchCo_Data.HumidityReading`; the contest data has no humidity table or column. The install fills it with 168 hourly readings for the warehouse from [`open-meteo-harrisburg-dec2020-replay.json`](data/weather/open-meteo-harrisburg-dec2020-replay.json) ([how we made it](data/weather/README.md)): real weather of 8-14 December 2020, chosen from nine Decembers and re-dated to the contest week. We add the column `dockRH`, our estimate of the humidity that this air reaches at the dock. **The app runs on it:** 25 hours in a row reach the 65% limit, which opens SCO issue `HUM-LOC-WARE-001-DEMO-20261212100000`, the damp-air entry on Sam's screen. The dock humidity KPI reads it through the cube `CrunchCoHumidity`. **Check:** `SELECT readingTime, dewPointC, dockRH FROM CrunchCo_Data.HumidityReading`, or `humidity.hours` in the live demo's [`/crunchco/api/monday`](https://warehouse-monday.swiftbotlab.workers.dev/crunchco/api/monday) (the three days on Sam's chart) | + |
| Embedded Python (3) | `CrunchCo.Humidity.Analyzer` (Open-Meteo parsing, dock RH from the dew point, damp spells), `CrunchCo.Setup.Loader` (dataset loader), `CrunchCo.BI.Util.ErrorSignature` (error grouping) | + |
| Docker container usage (2) | `Dockerfile` and `docker-compose.yml` on the SCO Community image 2026.1-1.7.3; launch and warehouse-task commands in DETAILS.md, *Run it* | + |
| IPM package deployment (2) | `module.xml`; install command and how to check it in *IPM* | + |
| Implement an InterSystems Community Idea (4) | [DPI-I-772](https://ideas.intersystems.com/ideas/DPI-I-772), production error stats: see DETAILS.md, *Community idea* | + |
| Find a bug in SCO (up to 3) | <!--BUGS-->Two new reproducible bugs filed on Dec 19: [#107](https://github.com/intersystems-community/sco-bug-reports/issues/107) (order line uids rewritten on POST, then deleted by PUT) and [#108](https://github.com/intersystems-community/sco-bug-reports/issues/108) (closeissue saves a non-string comment as an object reference). See *Bugs we hit in SCO*<!--/BUGS--> | <!--BUGS_ADDED-->+<!--/BUGS_ADDED--> |
| Video, 5 min or less (3) | <!--VIDEO-->[Sam's Monday morning, 4:38](https://youtu.be/6pKJ4oFXNQc)<!--/VIDEO--> | <!--VIDEO_ADDED-->+<!--/VIDEO_ADDED--> |
| First article on Developer Community (2) | <!--ARTICLE-->[Five things I learned building on Supply Chain Orchestrator's KPI and Issue APIs](https://community.intersystems.com/post/five-things-i-learned-building-supply-chain-orchestrators-kpi-and-issue-apis)<!--/ARTICLE--> | <!--ARTICLE_ADDED-->+<!--/ARTICLE_ADDED--> |
| Online demo (2) | <!--DEMO-->https://warehouse-monday.swiftbotlab.workers.dev (no sign-in; the data is in the page, so it shows without JavaScript; write-backs are real SCO writes as a limited demo user; how it is hosted (*Online demo*))<!--/DEMO--> | <!--DEMO_ADDED-->+<!--/DEMO_ADDED--> |
| Complete the survey (1) | <!--SURVEY-->Completed on Dec 19, 2026 ([confirmation](docs/survey-submitted.png))<!--/SURVEY--> | <!--SURVEY_ADDED-->+<!--/SURVEY_ADDED--> |
| Business Intelligence visualization (3) | <!--BI-->[Sam's supplier calls on Tableau Public](https://public.tableau.com/app/profile/swift.bot.labs/viz/WarehouseMonday-Samssuppliercalls/Samssuppliercalls), built from two IRIS views of SCO's data; no-JavaScript proof: Tableau's [static image](https://public.tableau.com/static/images/Wa/WarehouseMonday-Samssuppliercalls/Samssuppliercalls/1.png) and the workbook in [`bi/tableau/`](bi/tableau/) (*Tableau*)<br>![Tableau Public: Sam's supplier calls](docs/screenshots/bi-tableau.png)<!--/BI--> | <!--BI_ADDED-->+<!--/BI_ADDED--> |
| Second article on Developer Community (1) | Spanish translation of the first article: [Cinco cosas que aprendí construyendo sobre las API de KPI e Issues de Supply Chain Orchestrator](https://es.community.intersystems.com/post/cinco-cosas-que-aprend%C3%AD-construyendo-sobre-las-api-de-kpi-e-issues-de-supply-chain) | + |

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
