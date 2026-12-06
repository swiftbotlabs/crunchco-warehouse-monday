# Warehouse Monday: CrunchCo on InterSystems Supply Chain Orchestrator

**TL;DR.** One screen that tells Sam, the CrunchCo warehouse manager, what to do first on a Monday morning in December
(today is **Friday 11 December 2026** in the contest data). It is built on InterSystems Supply Chain Orchestrator (SCO)
and covers all four contest tasks:

| # | Task | What we built | Where |
|---|------|---------------|-------|
| 1 | Supplier on-time KPI | Analytics cube `CrunchCoSupplierDelivery` + SCO Business KPI `SupplierOnTimeDelivery` (by supplier, carrier, week) and issue KPI `InboundShipmentsLate` | `src/CrunchCo/BI`, `kpi/` |
| 2 | Next-expiring lot API | `GET /crunchco/api/lots/next/{item}`: the in-stock lot that expires next, skipping expired lots and lots that expire within 3 weeks; clear 400/404 errors; unit tests | `src/CrunchCo/API/Lots.cls` |
| 3 | Humidity alerts | Open-Meteo forecast ingested by an SCO Data Integration production (service, process, HTTP operation) with a recorded-file fallback; damp spells become SCO Issues | `src/CrunchCo/Humidity` |
| 4 | Warehouse dashboard | 5 cubes, 6 SCO KPIs, a one-screen web dashboard with a ranked "Do this first" list, plus the same data as an IRIS BI dashboard | `web/`, `src/CrunchCo/BI/Dashboard.cls` |

```bash
git clone <this repo> warehouse-monday && cd warehouse-monday
docker compose up -d --build        # about 3 minutes: builds SCO + loads data + cubes + KPIs + issues
open http://localhost:52773/crunchco/index.html      # sign in: superuser / SYS (local demo only)
```

![Warehouse Monday, first screen](docs/screenshots/dashboard-first-screen.png)

---

## Sam's Monday morning (the demo script)

1. **Open the dashboard** (`/crunchco/index.html`). Five tiles show the SCO KPIs with their thresholds: supplier on-time
   delivery **83%** (watch), **54%** of warehouse units can't ship to stores any more, **157** late store orders, **27**
   inbound trucks past the date we asked for, and peak dock humidity over the next 48 h.
2. **Read "Do this first".** The list is ranked from the KPIs and the open SCO issues, so Sam doesn't have to work out
   what matters most. On the contest data (with the weather of 6 December) it said, in order:
   1. Damp air at the docks Dec 6 14:00 to Dec 7 11:00 (est. 99% RH): keep doors shut, move cookies and candy canes away from the doors.
   2. Ship 93 overdue store orders ($8,673). They missed the ship date we committed to; pack them first with the lot the FEFO API picks.
   3. 4 items below minimum stock (worst: Candy Canes, 70 shippable vs 700): the inbound trucks are past their ETA, so check receiving first.
   4. and 5. Call Prairie Crunch Snacks (60% on time) and Golden Oven Bakery (64%).
   6. to 9. Check the dock after last night's damp spell; pull 5,091 expired units; mark down the 61,189 units that expire before Jan 1; warn stores about 64 late deliveries.
3. **Pick the lot to pack.** In "Which lot do we pack?" choose an item: the card shows the lot to take, the next two lots,
   and how many expired or too-soon lots it skipped. The same answer is available to the packing line as a REST call.
4. **Look at the details.** Supplier bars with the 80% / 90% thresholds, the 48 h dock humidity curve with the 65% line,
   stock and expiry per item with inbound ETAs, late store orders, and revenue by gift basket.
5. **Refresh the weather** with the button: it runs the SCO production, fetches the live Open-Meteo forecast and
   creates, updates or closes humidity issues.
6. **Open SCO itself.** The KPIs are in SCO's KPI API (`/api/SC/scbi/v1/kpi/...`), the late orders, late inbound shipments
   and damp spells are SCO Issues (`SC_Data.Issue`), and the IRIS BI dashboard *CrunchCo/Monday Morning* shows the cubes.

## How each part works

### 1. Supplier on-time delivery (cube + KPI)

*On time* means: the supply shipment was delivered on or before the **requested delivery date of its purchase order**
(the earliest one when a shipment carries several POs; the shipment's own requested date if no PO has one). We chose the
PO date because that is the promise the supplier made to us; the carrier's ETA moves with the shipment.

- Cube `CrunchCoSupplierDelivery` (one fact per supply shipment): dimensions supplier, arrival (Delivered / In transit),
  OTD status (On time / Late / In transit - late / In transit - on track), carrier and delivery week; measures
  `%COUNT`, `daysLate`, `lateShipments`; a detail listing of shipments.
- SCO KPI **`SupplierOnTimeDelivery`**: percentage, `[otd] = On time` over `[arrival] = Delivered`, breakdowns by supplier,
  carrier and week; watch below 90%, act below 80%. Result: 83% overall (1,381 of 1,667), Golden Oven Bakery 64%,
  Prairie Crunch Snacks 60%, everyone else 89-97%.
- SCO issue KPI **`InboundShipmentsLate`**: shipments still on the road with an ETA after the requested date. SCO
  creates one issue per shipment (27).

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

**Source.** [Open-Meteo](https://open-meteo.com/) hourly forecast (temperature, relative humidity, dew point,
precipitation) for the warehouse's coordinates in Harrisburg, PA. No API key is needed. Data is CC BY 4.0, by Open-Meteo.

**Production.** The installer adds three items to SCO's own production `SC.Core.BP.SCDefaultProduction`:

| Item | Class | Role |
|------|-------|------|
| CrunchCo Humidity Service | `CrunchCo.Humidity.Service` | timer, every hour (`CallInterval=3600`), setting `Source=live` |
| CrunchCo Humidity Process | `CrunchCo.Humidity.Process` | asks for the forecast; if the live call fails, falls back to the recorded file; stores readings, finds spells, syncs issues, rebuilds the humidity cube |
| CrunchCo Open-Meteo | `CrunchCo.Humidity.OpenMeteoOperation` | HTTP operation (`EnsLib.HTTP.OutboundAdapter`, TLS), 1 MB response cap |

**Recorded fallback.** `data/weather/open-meteo-harrisburg-recorded.json` is a real Open-Meteo response recorded on
2026-12-06 (it contains a damp spell on Dec 6-7). The installer loads it, so the dashboard has humidity data offline.
`POST /crunchco/api/humidity/refresh?source=recorded|live` runs the pipeline on demand (rate-limited to once per 30 s).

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
| Supplier on-time delivery | `SupplierOnTimeDelivery` | `CrunchCoSupplierDelivery` |
| Dock humidity, next 48 h, and open humidity issues | `WarehouseDampRisk` (watch 65%, act 80%) | `CrunchCoHumidity` |

The web page reads one endpoint, `GET /crunchco/api/monday`, which collects the KPI values through SCO's KPI API, the
open issues from `SC_Data.Issue`, and the stock and order details, and ranks the actions. It is a static page (no
framework, no external requests) and works on a phone. The same cubes are also in an IRIS BI dashboard:
`/csp/sc/_DeepSee.UserPortal.DashboardViewer.zen?DASHBOARD=CrunchCo/Monday%20Morning.dashboard`.

| Desktop | Phone | IRIS BI |
|---------|-------|---------|
| ![desktop](docs/screenshots/dashboard-desktop.png) | ![mobile](docs/screenshots/dashboard-mobile.png) | ![IRIS BI](docs/screenshots/iris-bi-dashboard.png) |

**Dates.** The contest dataset is a snapshot "as of" 2026-12-11, so stock, orders and shipments are judged against
that date (`CrunchCo.Config` `asOf`; set it to `live` to use the real date). Weather is always real time: the
humidity chart and issues use the forecast from the last fetch.

## Run it

### Docker (recommended)

```bash
docker compose up -d --build
docker compose logs -f crunchco         # wait for the IRIS startup to finish (the build already installed everything)
```

- Dashboard: http://localhost:52773/crunchco/index.html (superuser / SYS)
- SCO Management Portal: http://localhost:52773/csp/sys/%25CSP.Portal.Home.zen?$NAMESPACE=SC
- Ports are bound to `127.0.0.1` and the container is limited to 1.5 GB RAM.

Try a warehouse task from the command line:

```bash
curl -u superuser:SYS http://localhost:52773/crunchco/api/lots/next/PART003          # which lot to pack
curl -u superuser:SYS http://localhost:52773/crunchco/api/lots/next/PART003?asOf=2029-01-01   # 404 NO_SHIPPABLE_LOT
curl -u superuser:SYS -X POST http://localhost:52773/crunchco/api/humidity/refresh?source=live
curl -u superuser:SYS http://localhost:52773/api/SC/scbi/v1/kpi/values/SupplierOnTimeDelivery?expandDimension=supplier
curl -u superuser:SYS -X POST -H 'Content-Type: application/json' -d '{"kpi":"LateSalesOrders"}' \
     http://localhost:52773/api/SC/scbi/v1/kpiissues
```

With Podman: `podman-compose up -d --build` works the same way.

### IPM (into an existing SCO instance)

The app is an IPM module (`module.xml`). In the `SC` namespace of an SCO instance with IPM installed:

```objectscript
zpm "load /path/to/warehouse-monday -v"
```

It compiles the `CrunchCo` package, copies `data/`, `kpi/` and `web/` to `<mgr>/crunchco/`, and runs the installer.
**Check it worked:** the command ends with `[SC|crunchco-warehouse-monday] Activate SUCCESS`, `zpm "list"` shows
`crunchco-warehouse-monday 1.0.0`, and `scripts/smoke.sh` passes. (In SCO, IPM must be enabled for the SC namespace
first: `zn "%SYS"  zpm "enable -map -namespaces SC"`.)

### What the installer does

`do ##class(CrunchCo.Setup.Installer).Run("<appDir>")` is idempotent:

0. web apps `/crunchco` (static page) and `/crunchco/api` (REST, password login); TLS config for Open-Meteo; enables
   Analytics on `/csp/sc` (it ships disabled, so IRIS BI returns 403)
1. loads the contest dataset into `SC_Data` (31k rows, about 1 s; the CSV headers don't match the SCO column names,
   so the loader maps them explicitly)
2. settings; 3. recorded weather; 4. builds the 5 cubes and SCO's own cubes; 5. creates or updates the 6 KPIs through
   SCO's KPI API and reads each value back; 6. generates the KPI issues; 7. adds the humidity items to the SCO
   production; 8. imports the IRIS BI pivots and dashboard

## Tests

```bash
# unit tests (%UnitTest): 82 assertions, exit code 0 only if all pass
docker compose exec crunchco iris session IRIS -U SC '##class(CrunchCo.Tests.Run).Main()'
# HTTP smoke test of the running container (12 checks)
scripts/smoke.sh
# screenshots (Playwright): python tests/screenshots.py http://127.0.0.1:52773 docs/screenshots
```

- `CrunchCo.Tests.Lots` uses its own fixture item: expired, too-soon, on-the-cutoff-day, empty, other-site and later
  lots. It checks the pick order, the skip counts, every error code, and a control: with `minDays=0` the too-soon lot
  is picked, which shows that the 3-week rule is what excludes it.
- `CrunchCo.Tests.Humidity` checks dew point to dock RH, parsing and size or format rejection of payloads, spell
  detection (with a control: `minHours=2` finds the 2-hour spell that the 3-hour rule leaves out), and the SCO issue
  life cycle: create, update without duplicates, close when the spell leaves the forecast, reopen, and stay open once started.

## Bonus table

| Bonus | Points | Claimed | Evidence |
|-------|--------|---------|----------|
| Build your own dataset | 3 | Yes | `data/weather/open-meteo-harrisburg-recorded.json`: hourly weather we recorded for the warehouse location, used as input to the humidity alerts (stored in `CrunchCo_Data.HumidityReading`, cube `CrunchCoHumidity`) |
| Business Intelligence visualization (external BI tool) | 3 | No | We use IRIS BI inside SCO, not an external BI tool |
| Embedded Python | 3 | Yes | `CrunchCo.Humidity.Analyzer` (Open-Meteo parsing, dock RH, damp spells), `CrunchCo.Setup.Loader` (dataset loader) |
| Docker container | 2 | Yes | `Dockerfile`, `docker-compose.yml`; commands above, including warehouse tasks |
| IPM package | 2 | Yes | `module.xml`; install and check steps above |
| Online demo | 2 | No | |
| Video (5 min or less) | 3 | Pending | |
| SCO bug report | up to 3 | Yes | see [Bugs found in SCO](#bugs-found-in-sco) |
| Community Idea | 4 | No | |
| Survey | 1 | Pending | |
| Developer Community article | 2 + 1 | Pending | |

## Bugs found in SCO

Each was reproduced on `supplychainorchestrator-community:2026.1-1.7.3`. Steps to reproduce, observed and expected
results are in [docs/SCO-BUGS.md](docs/SCO-BUGS.md).

1. **An issue KPI with a description over 128 characters silently creates 0 issues.** KPI descriptions may be 512
   characters, `SC.Data.Issue.description` is 128, every issue save fails, and `POST /kpiissues` still answers 200 with
   `newIssue: 0`. Control: the same KPI with a short description creates all issues (110 of 110).
2. **`kpiMeasure` in MDX form (`[Measures].[x]`) is accepted, then double-wrapped**, and a KPI whose MDX fails returns
   HTTP 500 `<INVALID OREF>` instead of the MDX error. A condition with a non-existent member silently gives 0.
3. **IRIS BI returns 403 in the SC namespace** because `/csp/sc` ships with Analytics disabled.

## Project layout

```
src/CrunchCo/API        REST dispatch, FEFO lots, Monday summary, errors
src/CrunchCo/BI         5 cubes, helper functions, IRIS BI pivots and dashboard
src/CrunchCo/Humidity   production items, Embedded Python analyzer, issue sync, pipeline
src/CrunchCo/Setup      installer and dataset loader
src/CrunchCo/Tests      %UnitTest classes and runner
kpi/                    SCO KPI definitions (JSON, as sent to the KPI API)
data/                   contest dataset (MIT, InterSystems) and recorded weather
web/                    the dashboard (HTML, CSS, JS)
```

## Credits and licenses

- Code: MIT, see `LICENSE`.
- Dataset in `data/dataset`: the contest dataset by InterSystems (MIT, see `data/dataset/LICENSE-dataset`).
- Weather data: [Open-Meteo.com](https://open-meteo.com/), CC BY 4.0.
- `superuser` / `SYS` are the community image's local demo credentials. Change them before exposing the container anywhere.
