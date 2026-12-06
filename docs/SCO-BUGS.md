# SCO bugs found while building the Holiday Rush entry

Instance: `containers.intersystems.com/intersystems/supplychainorchestrator-community:2026.1-1.7.3`
(IRIS 2026.1.0.234.1com, arm64), namespace `SC`, contest dataset loaded.

## Bug 1: issue KPIs silently create 0 issues when the KPI description is longer than 128 characters

**What happens.** A KPI definition accepts a `description` of up to 512 characters
(`SC.Core.Analytics.KPI.KpiDefinition.description` is `MAXLEN = 512`). SCO copies the KPI
description into each generated issue, but `SC.Data.Issue.description` is `MAXLEN = 128`.
When the description is longer than 128 characters, every issue save fails, and nothing reports
the failure. `POST /api/SC/scbi/v1/kpiissues` answers HTTP 200 with
`totalImpactedRecords: N, newIssue: 0, existIssue: 0`. The scheduled task
`SC.Core.Tasks.UpdateKPIIssue` (run by `SC_MasterTask`) also produces no issues and logs no error.
The KPI looks healthy (its value and listing work), so users don't find out that issue management
is off for it.

**Steps to reproduce** (fresh community container with any SupplyShipment data loaded and
`SupplyShipmentCube` built):

1. Create an issue KPI whose description has 129 or more characters:
   ```bash
   curl -u superuser:SYS -X POST -H 'Content-Type: application/json' \
     http://localhost:52773/api/SC/scbi/v1/kpi/definitions -d '{
     "name":"LongDescInTransit","label":"In transit","type":"DeepSee","baseObject":"SupplyShipment",
     "status":"Active","issueKpi":true,"defaultIssueSeverity":2,
     "description":"Supply shipments still in transit. This description is deliberately longer than one hundred and twenty-eight characters to show the problem.",
     "deepseeKpiSpec":{"namespace":"SC","cube":"SupplyShipmentCube","kpiMeasure":"%COUNT","valueType":"raw",
       "kpiConditions":["[actualTimeOfArrival].[H1].[value].&[<null>]"]}}'
   ```
2. Force issue generation:
   `curl -u superuser:SYS -X POST -H 'Content-Type: application/json' -d '{"kpi":"LongDescInTransit"}' http://localhost:52773/api/SC/scbi/v1/kpiissues`
3. Observed: `{"kpi":"LongDescInTransit","totalImpactedRecords":110,"newIssue":0,"existIssue":0,"closedIssue":0}`,
   and `SELECT COUNT(*) FROM SC_Data.Issue WHERE triggerObjectId='LongDescInTransit'` returns 0.
4. Control: `PUT` the same definition with a description of 128 characters or fewer, then repeat step 2.
   Observed: `newIssue: 110` and 110 rows in `SC_Data.Issue`.

**Expected.** Either the KPI API rejects or warns about a description that cannot fit in an issue,
or issue creation truncates the description (or keeps the full text in `issueData`). The
`kpiissues` response and the task should report failed saves instead of `newIssue: 0`.

**Verified** on 2026-12-06 with our own KPI `InboundShipmentsLate`: a 202-character description
gave 27 impacted records and 0 new issues. A 63-character description gave 27 new issues.

## Bug 2: a KPI whose MDX fails returns `<INVALID OREF>` HTTP 500 instead of the MDX error, and `kpiMeasure` in MDX form is accepted but then double-wrapped

**What happens.**
- The API reference (Analytics API, *Introduction to the KPI API*) describes `kpiMeasure` as the
  "Cube measure in MDX format". A definition with `"kpiMeasure": "[Measures].[revenue]"` is
  accepted by `POST /kpi/definitions` (HTTP 200). `KpiApiImpl.ConstructKpiValueMdx` then builds
  `SELECT [Measures].[[Measures].[revenue]] ON 0 FROM [...]`, which is invalid. Only the bare name
  (`"revenue"`, like `"%COUNT"` in the tutorial) works.
- When the KPI MDX cannot run (bad measure, a member key that does not exist, and so on),
  `GET /kpi/values/{name}` returns HTTP 500 with
  `ERROR #5002: ObjectScript error: <INVALID OREF>ConstructKpiValueResponse+2^SC.Core.API.KPI.KpiApiImpl.1`
  (or `...ExtractKpiValueToArray+3...`). The real cause (for example
  `ERROR #5001: Build [otd].[H1].[status].&[On time] in cube [...]`) is lost, so the author can't
  tell what is wrong with the definition.

**Steps to reproduce.**
1. `POST /api/SC/scbi/v1/kpi/definitions` with
   `{"name":"RevMdxForm","type":"DeepSee","baseObject":"SalesOrderLine","status":"Active","deepseeKpiSpec":{"namespace":"SC","cube":"SalesOrderLineCube","kpiMeasure":"[Measures].[%COUNT]","valueType":"raw"}}`.
   Observed: HTTP 200, so the definition is stored.
2. `GET /api/SC/scbi/v1/kpi/values/RevMdxForm`. Observed: HTTP 500 `<INVALID OREF>ConstructKpiValueResponse+2`.
3. Same KPI with `"kpiMeasure":"%COUNT"`: the value is returned.
4. Same 500 when a condition cannot be resolved at query time: our cube had a two-level hierarchy
   and the condition `[otd].[H1].[status].&[On time]` used a child-level key. `%DeepSee.ResultSet`
   reports `ERROR #5001: Build [otd].[H1].[status].&[On time] in cube [CrunchCoSupplierDelivery]`,
   but the KPI values API only returns `<INVALID OREF>ExtractKpiValueToArray+3`.
   (A condition naming a non-existent member of a one-level hierarchy, such as
   `[actualTimeOfArrival].[H1].[value].&[NoSuchMember]` on `SupplyShipmentCube`, gives no error at
   all: the KPI value is 0. A typo in a condition is therefore never reported.)

**Expected.** Validate `kpiMeasure` and the conditions on create or update (or accept both measure
spellings), and pass the DeepSee error text through in the values response.

Verified 2026-12-06: steps 1-3 on the predefined `SalesOrderLineCube` (HTTP 200 on create, then
HTTP 500 `<INVALID OREF>ConstructKpiValueResponse+2` on values). Step 4 on our own cube.

## Bug 3: the IRIS BI User Portal answers 403 Forbidden in the SC namespace (Analytics is disabled on /csp/sc)

**What happens.** The community image's web application `/csp/sc` (the default application of
namespace `SC`) has `DeepSeeEnabled = 0`. Any IRIS BI page in the SC namespace, such as the
User Portal or the Dashboard Viewer, therefore returns HTTP 403 Forbidden, even for `superuser`.
SCO ships its own cubes (`SupplyShipmentCube`, `SalesOrderCube`, `ISSUECUBE`, ...) and the docs
point users to analytics on them, but the portal can't show them until someone changes the web
application's security settings by hand.

**Steps to reproduce** (fresh `supplychainorchestrator-community:2026.1-1.7.3` container, passwords unexpired):
1. `curl -s -o /dev/null -w '%{http_code}\n' -u superuser:SYS 'http://localhost:52773/csp/sc/_DeepSee.UserPortal.Home.zen'`
   (any `_DeepSee.*.zen` page in `/csp/sc`). Observed: `403`.
2. In `%SYS`: `do ##class(Security.Applications).Get("/csp/sc", .p) write p("DeepSeeEnabled")`. Observed: `0`.
3. Control: `set p("DeepSeeEnabled")=1 do ##class(Security.Applications).Modify("/csp/sc", .p)`, then repeat step 1.
   Observed: `200`, and the dashboards render.

**Expected.** Analytics enabled on the SC namespace's web application out of the box, or a note in
the SCO docs saying it has to be enabled.

**Verified** 2026-12-06 with `_DeepSee.UserPortal.DashboardViewer.zen?DASHBOARD=CrunchCo/Monday%20Morning.dashboard`:
403 before and 200 after the change. Our installer (`CrunchCo.Setup.Installer.SystemSetup`) now makes the change.
