# Warehouse Monday: CrunchCo on InterSystems Supply Chain Orchestrator

**TL;DR.** One screen that tells Sam, the CrunchCo warehouse manager, what to do first on a Monday morning in December
(today is **Friday 11 December 2026** in the contest data; the demo clock is 07:00 that morning), and what waiting costs.
It is built on InterSystems Supply Chain Orchestrator (SCO), covers all four contest tasks, and writes Sam's decisions
back into SCO.

**The top of Sam's screen this morning.** The first entries of *Do this first*, word for word, and what Sam does:

1. **Ship 93 overdue store orders ($8,673).** They missed the ship date we committed to; the lot API says which lot to pack for each.
2. **Damp air at the docks Sat Dec 12 10:00 to Sun Dec 13 10:00 (est. 77% RH).** Keep the dock doors shut and move cookies and candy canes away from them; the alert is an SCO Issue that Sam closes with one click and a note.
3. **4 items below minimum stock, worst: Candy Canes (12 ct).** Before it buys anything, the server re-checks each item against the trucks due in time and the open store orders, and the entry then reads "No PO needed" for three of them. For Candy Canes that is 70 + 1,368 - 676 = 762 against a minimum of 700, so no PO; only one order is written into SCO: **Draft PO: 360 x Dark Chocolate Santas**.
4. **Call Golden Oven Bakery: kept 56.5% of its delivery promises, and only 63.7% came by the date we needed.**
5. **Call Prairie Crunch Snacks: kept 57.3% of its delivery promises, and only 59.6% came by the date we needed.**

Further down, the shortage outlook: **Chase Harvest Hollow Nut Co. instead of paying for a rush.** 362 open store orders can't ship from the shelf until trucks arrive; for Candy Canes (12 ct), waiting keeps as many orders on time as reordering or rushing unless the late trucks slip 4 more days.

![Warehouse Monday, first screen](docs/screenshots/dashboard-first-screen.png)

**Try it live, no sign-in:** https://warehouse-monday.swiftbotlab.workers.dev (shared sandbox, data resets every 6 hours)

**Demo video:** <!--VIDEO_TLDR-->[Sam's Monday morning, 4:38](https://youtu.be/6pKJ4oFXNQc)<!--/VIDEO_TLDR--> · **On Open Exchange:** [Warehouse Monday](https://openexchange.intersystems.com/package/Warehouse-Monday-2)

## Install

```bash
git clone https://github.com/swiftbotlabs/crunchco-warehouse-monday.git warehouse-monday && cd warehouse-monday
docker compose up -d --build        # 4 min 31 s on a clean machine (measured, below): SCO + data + cubes + KPIs + issues
open http://localhost:52773/crunchco/index.html      # sign in: superuser / SYS (local demo only)
./scripts/poc.sh                    # decide, re-check, refuse a covered PO, write one, read it back from SCO
```

**Already running SCO?** Install it from the community package registry (IPM, version 1.0.3) in the SC namespace:
`zpm "install crunchco-warehouse-monday"` ([full steps for a fresh SCO](https://github.com/swiftbotlabs/crunchco-warehouse-monday/blob/main/DETAILS.md#ipm-into-an-existing-sco-instance)).

**Everything else** (how each part works, the review questions, every reviewer objection with its evidence, the tests,
the bugs) is in the full write-up, [DETAILS.md](DETAILS.md). Every number in this README is copied from there or from the
app's own screen, and `tests/readme_numbers.py --readme DETAILS.md` re-derives the write-up's numbers from the running app.

## It refuses the purchase orders a threshold dashboard would place

A threshold dashboard sees four items below their minimum and reorders all four. Warehouse Monday counts the trucks due
in time and the stock already owed to open store orders first, and the server enforces it: a PO the trucks already cover
gets `409 COVERED_BY_INBOUND`, a confirmed quantity that no longer matches the live data gets `409 STALE_PROPOSAL`, and
nothing is written in either case. The one order still needed goes into SCO through SCO's own purchase order API and is
read back.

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
it back, close the humidity issue) and exits non-zero if any step fails ([expected output](https://github.com/swiftbotlabs/crunchco-warehouse-monday/blob/main/DETAILS.md#one-command-poc)).
Unit tests: `CrunchCo.Tests.WriteBack:TestRecheckCovered`, `CrunchCo.Tests.Outlook:TestOptions`.

## What it uses inside SCO

Sam's decisions land as SCO records that SCO's own screens and APIs show, not in a side database:

| SCO feature | How Warehouse Monday uses it | Code |
|---|---|---|
| Business KPIs and the KPI API | Eight KPI definitions created through SCO's KPI API at install (both supplier on-time KPIs, late inbound, damp risk, expiring stock, late orders, revenue, integration errors); the dashboard tiles read their values through the same API | `kpi/*.json`, `CrunchCo.Setup.Installer`, `CrunchCo.API.Monday` |
| Issues | Damp spells become SCO issues next to the KPI issues; "Done" closes one through `IssueApiImpl.CloseIssue` with Sam's note | `CrunchCo.Humidity.Issues`, `CrunchCo.API.Actions` |
| Purchase order data API | The draft PO and its line go in through `PurchaseOrderApiImpl.CreatePurchaseOrder` and `PurchaseOrderLineApiImpl.CreatePurchaseOrderLine`, then are read back; if the line fails, the header is removed | `CrunchCo.API.Actions` |
| Data Integration production | Weather service, process and HTTP operation added to SCO's own `SC.Core.BP.SCDefaultProduction` | `CrunchCo.Humidity.*` |
| SCO data model | The re-check and the shortage outlook read SCO's sales orders, BOM, demand plan, inventory and supply shipment ETAs directly | `CrunchCo.API.Outlook`, `CrunchCo.API.Cost`, `CrunchCo.API.Lots` |
| Cubes and IRIS BI | SCO's cube build task, cubes of ours on SCO's tables, an IRIS BI dashboard, and SQL views for Tableau | `CrunchCo.BI.*`, `bi/` |

## What it does not do

**It does not rank by money.** *Do this first* orders its entries by a fixed score for each kind of entry
(`CrunchCo.API.Monday`, `Actions`): overdue store orders, the damp-air alert, stock below minimum, supplier calls,
expired stock, then stock that expires before Jan 1. So "61,189 units ($317,034) expire before Jan 1 and can't ship"
sits 8th, below "Ship 93 overdue store orders ($8,673)", although it is the bigger number. Part of that is deliberate:
the $317,034 is the purchase cost of stock that can no longer reach a store basket whatever Sam does this morning, while
the entries above it change what happens today. But that entry also loses money every day it waits: wait a week and
20,531 units ($91,646) expire before anyone can sell or donate them. A ranking by the cost of waiting would put it
higher. That is a gap in the judged code; the "If it waits" figures under every entry are there so Sam can see it.

**It does not use SCO's Scenario Analysis or Workflow.** The wait, reorder or rush comparison runs inside the app on
SCO's live tables: for each short SKU it fills the open store orders in ship-date order, takes each supplier's lead time
from its own delivered shipments in SCO (the median, and the fastest quarter for a rush), and finds the slip at which
each option starts to beat waiting. It does this on every page load, and the server repeats the stock check right before
it writes a purchase order, which is where the two HTTP 409 refusals come from. The trade-off: the options are not saved
as SCO scenarios, so a planner can't reopen them in SCO's own screens, and decisions go in as SCO records (a draft
purchase order, a closed issue) rather than as Workflow tasks.

## The four contest tasks

| # | Task | What it does | Details |
|---|------|--------------|---------|
| 1 | Supplier on-time KPI | Two SCO Business KPIs by supplier, carrier and week: *kept its promise* (the supplier's committed date) and *met our need* (our requested date) | [Supplier on-time delivery](https://github.com/swiftbotlabs/crunchco-warehouse-monday/blob/main/DETAILS.md#1-supplier-on-time-delivery-cube--two-kpis) |
| 2 | Next-expiring lot API | `GET /crunchco/api/lots/next/{item}`: the in-stock lot that expires next, skipping expired lots and lots too close to ship | [Lot API](https://github.com/swiftbotlabs/crunchco-warehouse-monday/blob/main/DETAILS.md#2-next-expiring-lot-rest-api-fefo) |
| 3 | Humidity alerts | Weather through SCO's production; damp spells at the dock become SCO issues | [Humidity alerts](https://github.com/swiftbotlabs/crunchco-warehouse-monday/blob/main/DETAILS.md#3-humidity-alerts-data-integration--issues) |
| 4 | Warehouse dashboard | One screen: SCO KPIs, a ranked *Do this first* with what waiting costs, write-backs into SCO, the shortage outlook | [Dashboard](https://github.com/swiftbotlabs/crunchco-warehouse-monday/blob/main/DETAILS.md#4-dashboard-cubes--kpis--one-screen) |

**Numbers that look like they disagree, and don't:** below the minimum vs still short once the trucks are counted; will
the open orders ship vs will the shelf stay at its minimum; SCO's demand plan vs the orders already booked. The
arithmetic for each pair: [Three pairs of numbers](https://github.com/swiftbotlabs/crunchco-warehouse-monday/blob/main/DETAILS.md#three-pairs-of-numbers-that-look-like-they-disagree).
The live demo runs the judged code: [how we know](https://github.com/swiftbotlabs/crunchco-warehouse-monday/blob/main/DETAILS.md#judged-code-and-the-demo).

## Tests

```bash
docker compose exec crunchco iris session IRIS -U SC '##class(CrunchCo.Tests.Run).Main()'   # unit tests (%UnitTest)
scripts/smoke.sh                                                                                # HTTP smoke test
python3 tests/readme_numbers.py http://127.0.0.1:52773 --readme DETAILS.md                     # every number, re-derived
tests/e2e/run.sh http://127.0.0.1:52773                                                         # browser test of the write-backs
```

Recorded clean-clone run of the judged code: [`tests/clean-install-run.txt`](tests/clean-install-run.txt); the IPM route
from a fresh SCO container: [`tests/ipm-install-run.txt`](tests/ipm-install-run.txt). More in [Tests](https://github.com/swiftbotlabs/crunchco-warehouse-monday/blob/main/DETAILS.md#tests).

## Bonus table

Bonus claims for the contest, in the organisers' template (Bonus Title | Proof | Added).

| Bonus Title | Proof | Added |
|-------------|-------|-------|
| Build your own dataset (3) | New table `CrunchCo_Data.HumidityReading` and cube `CrunchCoHumidity`, loaded from our own weather datasets ([`data/weather/`](data/weather/README.md)): the input to the humidity alerts and the dock humidity KPI | + |
| Embedded Python (3) | `CrunchCo.Humidity.Analyzer` (Open-Meteo parsing, dock RH from the dew point, damp spells), `CrunchCo.Setup.Loader` (dataset loader), `CrunchCo.BI.Util.ErrorSignature` (error grouping) | + |
| Docker container usage (2) | `Dockerfile` and `docker-compose.yml` on the SCO Community image 2026.1-1.7.3; launch and warehouse-task commands in [Run it](https://github.com/swiftbotlabs/crunchco-warehouse-monday/blob/main/DETAILS.md#run-it) | + |
| IPM package deployment (2) | `module.xml`; install command and how to check it in [IPM](https://github.com/swiftbotlabs/crunchco-warehouse-monday/blob/main/DETAILS.md#ipm-into-an-existing-sco-instance) | + |
| Implement an InterSystems Community Idea (4) | [DPI-I-772](https://ideas.intersystems.com/ideas/DPI-I-772), production error stats: see [section 5](https://github.com/swiftbotlabs/crunchco-warehouse-monday/blob/main/DETAILS.md#5-community-idea-production-error-stats-dpi-i-772) | + |
| Find a bug in SCO (up to 3) | <!--BUGS-->Three new reproducible bugs filed: [#107](https://github.com/intersystems-community/sco-bug-reports/issues/107) (order line uids rewritten on POST, then deleted by PUT), [#108](https://github.com/intersystems-community/sco-bug-reports/issues/108) (closeissue saves a non-string comment as an object reference) and [#119](https://github.com/intersystems-community/sco-bug-reports/issues/119) (KPI definitions accept a dimension that is not in the cube, then answer 500 or a wrong 0). #107 and #108 were filed on Dec 19; #119 on Dec 21, after the code freeze (a report on SCO itself, found while building; our code did not change). See [Bugs we hit in SCO](https://github.com/swiftbotlabs/crunchco-warehouse-monday/blob/main/DETAILS.md#bugs-we-hit-in-sco)<!--/BUGS--> | <!--BUGS_ADDED-->+<!--/BUGS_ADDED--> |
| Video, 5 min or less (3) | <!--VIDEO-->[Sam's Monday morning, 4:38](https://youtu.be/6pKJ4oFXNQc)<!--/VIDEO--> | <!--VIDEO_ADDED-->+<!--/VIDEO_ADDED--> |
| First article on Developer Community (2) | <!--ARTICLE-->[Five things I learned building on Supply Chain Orchestrator's KPI and Issue APIs](https://community.intersystems.com/post/five-things-i-learned-building-supply-chain-orchestrators-kpi-and-issue-apis)<!--/ARTICLE--> | <!--ARTICLE_ADDED-->+<!--/ARTICLE_ADDED--> |
| Online demo (2) | <!--DEMO-->https://warehouse-monday.swiftbotlab.workers.dev (no sign-in; the data is in the page, so it shows without JavaScript; write-backs are real SCO writes as a limited demo user; [how it is hosted](https://github.com/swiftbotlabs/crunchco-warehouse-monday/blob/main/DETAILS.md#online-demo))<!--/DEMO--> | <!--DEMO_ADDED-->+<!--/DEMO_ADDED--> |
| Complete the survey (1) | <!--SURVEY-->Completed on Dec 19, 2026 ([confirmation](docs/survey-submitted.png))<!--/SURVEY--> | <!--SURVEY_ADDED-->+<!--/SURVEY_ADDED--> |
| Business Intelligence visualization (3) | <!--BI-->[Sam's supplier calls on Tableau Public](https://public.tableau.com/app/profile/swift.bot.labs/viz/WarehouseMonday-Samssuppliercalls/Samssuppliercalls), built from two IRIS views of SCO's data; no-JavaScript proof: Tableau's [static image](https://public.tableau.com/static/images/Wa/WarehouseMonday-Samssuppliercalls/Samssuppliercalls/1.png) and the workbook in [`bi/tableau/`](bi/tableau/) ([details](https://github.com/swiftbotlabs/crunchco-warehouse-monday/blob/main/DETAILS.md#tableau-sams-supplier-calls))<br>![Tableau Public: Sam's supplier calls](docs/screenshots/bi-tableau.png)<!--/BI--> | <!--BI_ADDED-->+<!--/BI_ADDED--> |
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
