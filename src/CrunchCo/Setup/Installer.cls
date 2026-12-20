/// One-step setup of the CrunchCo app in the SC namespace. Idempotent: safe to run again.
///   do ##class(CrunchCo.Setup.Installer).Run("/home/irisowner/crunchco")
Class CrunchCo.Setup.Installer
{

/// Production items added to the SCO production.
Parameter PRODUCTION = "SC.Core.BP.SCDefaultProduction";

ClassMethod Run(appDir As %String = "/home/irisowner/crunchco", verbose As %Boolean = 1) As %Status
{
    set sc = $$$OK
    // IPM runs this inside its own transaction and commits it afterwards; some SCO calls below end the caller's
    // transaction, and IPM's commit then fails with <COMMAND> ... *NoTransaction. Each step puts $TLEVEL back.
    set tl = $tlevel
    try {
        do ..Log(verbose, "0/8 Web applications /crunchco and /crunchco/api, TLS config for Open-Meteo")
        $$$ThrowOnError(..SystemSetup(appDir))
        do ..Log(verbose, "1/8 Fetching the contest dataset (organisers' setup repository, pinned commit, SHA-256 checked)")
        set f = {}.%FromJSON(##class(CrunchCo.Setup.Loader).FetchDataset(appDir_"/data/dataset"))
        do ..Log(verbose, "    "_f.fetched.%Size()_" downloaded, "_f.present.%Size()_" already present")
        if 'f.ok $$$ThrowStatus($$$ERROR($$$GeneralError, "Dataset fetch failed: "_f.errors.%ToJSON()))
        do ..Log(verbose, "    Loading the CrunchCo dataset into SC_Data")
        set r = {}.%FromJSON(##class(CrunchCo.Setup.Loader).LoadAll(appDir_"/data/dataset", verbose))
        if 'r.ok $$$ThrowStatus($$$ERROR($$$GeneralError, "Dataset load reported errors"))

        do ..KeepTLevel(tl, verbose)
        do ..Log(verbose, "2/8 Settings")
        // readings stored before v1.1 used the key location|time; they are now location|source|time
        &sql(DELETE FROM CrunchCo_Data.HumidityReading WHERE uid NOT LIKE '%|%|%')
        set ^CrunchCo.Config("weatherFile") = appDir_"/data/weather/open-meteo-harrisburg-recorded.json"
        set ^CrunchCo.Config("demoWeatherFile") = appDir_"/data/weather/open-meteo-harrisburg-dec2020-replay.json"

        do ..KeepTLevel(tl, verbose)
        do ..Log(verbose, "3/8 Weather in the current mode ("_##class(CrunchCo.Config).WeatherMode()_"; demo = replay aligned with the as-of date)")
        set h = ##class(CrunchCo.Humidity.Pipeline).RunOnce("auto")
        do ..Log(verbose, "    "_h.stored.stored_" hourly readings, "_h.spells.%Size()_" damp spell(s)")

        do ..KeepTLevel(tl, verbose)
        do ..Log(verbose, "4/8 Building cubes")
        for cube = "CrunchCoSupplierDelivery", "CrunchCoSupplierDelivered", "CrunchCoInventory", "CrunchCoSalesOrders", "CrunchCoSalesLines", "CrunchCoHumidity", "CrunchCoIntegrationEvents" {
            $$$ThrowOnError(##class(%DeepSee.Utils).%BuildCube(cube, 0, 0))
            do ..Log(verbose, "    "_cube_" built")
        }
        // the predefined SCO cubes too, so SCO's own UI and the Analyzer have data
        set st = ##class(SC.Core.Tasks.BuildCubes).%New().OnTask()
        // on a fresh instance SCO's own task may be building the same cube at that moment (ERROR #20005, cube lock): wait, retry
        for try = 1:1:3 {
            quit:$$$ISOK(st)
            quit:$system.Status.GetErrorText(st)'["#20005"
            do ..KeepTLevel(tl, 0)
            hang 10
            set st = ##class(SC.Core.Tasks.BuildCubes).%New().OnTask()
        }
        do ..Log(verbose, "    SCO predefined cubes: "_$select($$$ISOK(st): "built", 1: $system.Status.GetErrorText(st)))

        do ..KeepTLevel(tl, verbose)
        do ..Log(verbose, "5/8 Business KPIs (SCO KPI API)")
        $$$ThrowOnError(..InstallKpis(appDir_"/kpi", verbose))

        do ..KeepTLevel(tl, verbose)
        do ..Log(verbose, "6/8 KPI issues (SCO Issue Management)")
        new %request, %response
        set %request = ##class(%CSP.Request).%New(), %response = ##class(%CSP.Response).%New()
        for kpi = "InboundShipmentsLate", "LateSalesOrders" {
            set res = ##class(SC.Core.API.KPI.IssueApiImpl).UpdateKpiIssues({"kpi":(kpi)})
            do ..Log(verbose, "    "_kpi_": "_$select($isobject(res): res.%ToJSON(), 1: res))
        }

        do ..KeepTLevel(tl, verbose)
        do ..Log(verbose, "7/8 Humidity integration in the SCO production")
        $$$ThrowOnError(..InstallProduction())

        do ..KeepTLevel(tl, verbose)
        do ..Log(verbose, "8/8 IRIS BI dashboard, and the read-only SQL login for external BI tools (bireader)")
        $$$ThrowOnError(##class(CrunchCo.BI.Dashboard).Install())
        // only when a password is given (the Docker build sets one): an IPM install into an existing SCO instance
        // gets no login with a known password unless its admin asks for one
        set biPw = $system.Util.GetEnviron("BI_PASSWORD")
        if biPw '= "" {
            $$$ThrowOnError(..BIReader(biPw))
        } else {
            do ..Log(verbose, "    BI_PASSWORD not set: no bireader login (see README section 8; ##class(CrunchCo.Setup.Installer).BIReader(pw))")
        }
        do ..KeepTLevel(tl, verbose)
        do ..Log(verbose, "Done. Open http://localhost:52773/crunchco/index.html")
    } catch ex {
        set sc = ex.AsStatus()
        do ..Log(1, "SETUP FAILED: "_$system.Status.GetErrorText(sc))
    }
    do ..KeepTLevel(tl, 0)
    quit sc
}

/// Put the transaction level back to what the caller had (see Run).
ClassMethod KeepTLevel(tl As %Integer, verbose As %Boolean = 1)
{
    quit:$tlevel=tl
    do ..Log(verbose, "    (transaction level "_$tlevel_" after this step, restored to "_tl_")")
    while $tlevel > tl { tcommit }
    while $tlevel < tl { tstart }
}

/// Create or update every KPI definition in dir (*.json) through SC.Core.API.KPI.KpiApiImpl,
/// the implementation behind POST/PUT /api/SC/scbi/v1/kpi/definitions.
ClassMethod InstallKpis(dir As %String, verbose As %Boolean = 1) As %Status
{
    set rs = ##class(%File).FileSetFunc(dir, "*.json")
    set n = 0
    while rs.%Next() {
        set f = ##class(%Stream.FileCharacter).%New()
        $$$ThrowOnError(f.LinkToFile(rs.Name))
        set def = {}.%FromJSON(f)
        if $isobject(##class(SC.Core.API.KPI.KpiApiImpl).GetKpiDefinitionByName(def.name)) {
            set res = ##class(SC.Core.API.KPI.KpiApiImpl).UpdateKpiDefinition(def.name, def)
        } else {
            set res = ##class(SC.Core.API.KPI.KpiApiImpl).CreateKpiDefinition(def)
        }
        if '$isobject(##class(SC.Core.API.KPI.KpiApiImpl).GetKpiDefinitionByName(def.name)) {
            set failed = $get(failed)_" "_def.name
            continue
        }
        // read the value back through the same API: a KPI whose MDX fails is not "installed"
        set vals = ##class(CrunchCo.API.Monday).KpiValues(def.name)
        if '$isobject(vals) set failed = $get(failed)_" "_def.name_"(value)" continue
        set n = n + 1
        do ..Log(verbose, "    "_def.name_" = "_$select(vals.%Size(): vals.%Get(0).value, 1: "(no value)"))
    }
    quit:$get(failed)'="" $$$ERROR($$$GeneralError, "KPI install failed:"_failed)
    quit:n=0 $$$ERROR($$$GeneralError, "No KPI definitions found in "_dir)
    quit $$$OK
}

/// Add the humidity service, process and Open-Meteo operation to the SCO production (enabled).
ClassMethod InstallProduction() As %Status
{
    set prodName = ..#PRODUCTION
    set prod = ##class(Ens.Config.Production).%OpenId(prodName)
    quit:'$isobject(prod) $$$ERROR($$$GeneralError, "Production "_prodName_" not found")
    set items = $listbuild(
        $listbuild("CrunchCo Humidity Service", "CrunchCo.Humidity.Service", "CallInterval=3600|Source=auto"),
        $listbuild("CrunchCo Humidity Process", "CrunchCo.Humidity.Process", ""),
        $listbuild("CrunchCo Open-Meteo", "CrunchCo.Humidity.OpenMeteoOperation", "HTTPServer=api.open-meteo.com|HTTPPort=443|SSLConfig=CrunchCoTLS|ResponseTimeout=20"))
    set ptr = 0
    while $listnext(items, ptr, spec) {
        set name = $list(spec, 1)
        set item = ""
        for i=1:1:prod.Items.Count() { if prod.Items.GetAt(i).Name = name set item = prod.Items.GetAt(i) quit }
        if '$isobject(item) {
            set item = ##class(Ens.Config.Item).%New()
            set item.Name = name, item.ClassName = $list(spec, 2), item.PoolSize = 1, item.Enabled = 1
            do prod.Items.Insert(item)
        }
        set settings = $list(spec, 3)
        for j=1:1:$length(settings, "|") {
            set kv = $piece(settings, "|", j) continue:kv=""
            set key = $piece(kv, "="), val = $piece(kv, "=", 2, *)
            set target = $select(key = "CallInterval": "Adapter", key [ "HTTP": "Adapter", key = "SSLConfig": "Adapter", key = "ResponseTimeout": "Adapter", 1: "Host")
            set found = 0
            for k=1:1:item.Settings.Count() { set s = item.Settings.GetAt(k) if s.Name = key set s.Value = val, s.Target = target, found = 1 }
            if 'found { set s = ##class(Ens.Config.Setting).%New(), s.Name = key, s.Value = val, s.Target = target do item.Settings.Insert(s) }
        }
    }
    set sc = prod.%Save()
    quit:$$$ISERR(sc) sc
    set sc = ##class(Ens.Director).UpdateProduction()
    quit sc
}

ClassMethod Log(verbose As %Boolean, msg As %String)
{
    write:verbose msg, !
}

/// SQL login for external BI tools (the Superset report in bi/, or Power BI / Tableau over ODBC/JDBC): user
/// bireader with role CrunchCoBIReader = READ on the SC databases and SELECT on the two views CrunchCo_BI.SupplierShipment
/// and CrunchCo_BI.WhomToCall. No other table, no write, no procedure. Run() calls it with the build argument
/// BI_PASSWORD (docker-compose.yml; default "bireader", local demo only, like superuser / SYS).
ClassMethod BIReader(pw As %String) As %Status
{
    quit:pw="" $$$ERROR($$$GeneralError, "BIReader: a password is required")
    set sc = ..BIReaderLogin(pw)
    quit:$$$ISERR(sc) sc
    set r = ##class(%SQL.Statement).%ExecDirect(, "GRANT SELECT ON CrunchCo_BI.SupplierShipment, CrunchCo_BI.WhomToCall TO CrunchCoBIReader")
    quit $select(r.%SQLCODE < 0: $$$ERROR($$$GeneralError, "GRANT failed: "_r.%SQLCODE_" "_r.%Message), 1: $$$OK)
}

/// %SYS part of BIReader: the role and the user (created, or updated when they exist).
ClassMethod BIReaderLogin(pw As %String) As %Status
{
    new $namespace
    set $namespace = "%SYS"
    set res = "%DB_SC:R,%DB_SCSECONDARY:R,%DB_ENSLIB:R"
    if ##class(Security.Roles).Exists("CrunchCoBIReader") {
        set p("Resources") = res
        set sc = ##class(Security.Roles).Modify("CrunchCoBIReader", .p)
    } else {
        set sc = ##class(Security.Roles).Create("CrunchCoBIReader", "Read-only SQL access to the CrunchCo_BI views for external BI tools", res)
    }
    quit:$$$ISERR(sc) sc
    if ##class(Security.Users).Exists("bireader") {
        kill p
        set p("Password") = pw, p("Roles") = "CrunchCoBIReader", p("NameSpace") = "SC", p("Enabled") = 1
        quit ##class(Security.Users).Modify("bireader", .p)
    }
    quit ##class(Security.Users).Create("bireader", "CrunchCoBIReader", pw, "CrunchCo BI reader (read-only SQL)", "SC")
}

/// %SYS-level setup: the TLS client config used for Open-Meteo and the two web applications.
/// /crunchco      static dashboard files (no data in them; unauthenticated)
/// /crunchco/api  REST API, password login, runs in namespace SC
/// /csp/sc        (SCO's own) gets Analytics enabled so the IRIS BI dashboard opens
ClassMethod SystemSetup(appDir As %String) As %Status
{
    new $namespace
    set $namespace = "%SYS"
    if '##class(Security.SSLConfigs).Exists("CrunchCoTLS") {
        set p("Description") = "CrunchCo outbound TLS (Open-Meteo)", p("Type") = 0
        set sc = ##class(Security.SSLConfigs).Create("CrunchCoTLS", .p)
        quit:$$$ISERR(sc) sc
    }
    // write-back from the dashboard needs USE on this resource (superuser has it through %All)
    if '##class(Security.Resources).Exists("CrunchCo_Actions") {
        set sc = ##class(Security.Resources).Create("CrunchCo_Actions", "Warehouse Monday: close SCO issues and draft purchase orders", "")
        quit:$$$ISERR(sc) sc
    }
    if '##class(Security.Roles).Exists("CrunchCoWarehouseLead") {
        set sc = ##class(Security.Roles).Create("CrunchCoWarehouseLead", "Warehouse Monday write-back (close issues, draft purchase orders)", "CrunchCo_Actions:U")
        quit:$$$ISERR(sc) sc
    }
    kill p
    set p("NameSpace") = "SC", p("Enabled") = 1, p("DispatchClass") = "CrunchCo.API.Dispatch"
    set p("AutheEnabled") = 32, p("Description") = "CrunchCo Monday Morning REST API", p("MatchRoles") = ""
    set sc = $select(##class(Security.Applications).Exists("/crunchco/api"): ##class(Security.Applications).Modify("/crunchco/api", .p), 1: ##class(Security.Applications).Create("/crunchco/api", .p))
    quit:$$$ISERR(sc) sc
    kill p
    set p("NameSpace") = "SC", p("Enabled") = 1, p("Path") = appDir_"/web/", p("ServeFiles") = 1
    set p("AutheEnabled") = 64, p("Description") = "CrunchCo Monday Morning dashboard (static files only)", p("CookiePath") = "/crunchco/"
    set p("Recurse") = 0, p("IsNameSpaceDefault") = 0
    set sc = $select(##class(Security.Applications).Exists("/crunchco"): ##class(Security.Applications).Modify("/crunchco", .p), 1: ##class(Security.Applications).Create("/crunchco", .p))
    quit:$$$ISERR(sc) sc
    // the SC namespace's default web app ships with Analytics (DeepSee) disabled, which makes the
    // IRIS BI User Portal and the "CrunchCo/Monday Morning" dashboard answer 403
    if ##class(Security.Applications).Exists("/csp/sc") {
        kill p
        set p("DeepSeeEnabled") = 1
        set sc = ##class(Security.Applications).Modify("/csp/sc", .p)
    }
    quit sc
}

}
