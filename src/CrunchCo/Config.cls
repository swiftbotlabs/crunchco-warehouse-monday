/// Central settings for the CrunchCo Monday Morning app.
/// Every value can be overridden at runtime in ^CrunchCo.Config(key) without recompiling.
Class CrunchCo.Config
{

/// The contest snapshot is "as of Friday 2026-12-11". All date logic (expiry windows,
/// late orders) is evaluated against this date unless ^CrunchCo.Config("asOf") is set
/// to another ODBC date, or to "live" to use the real system date.
Parameter ASOF = "2026-12-11";

/// Lots expiring sooner than this many days cannot be shipped to stores (contest rule: 3 weeks).
Parameter MINSHELFDAYS = 21;

/// The one regional warehouse.
Parameter WAREHOUSE = "LOC-WARE-001";

/// Temperature (deg C) of the draughty dock / receiving zone where outside air leaks in.
/// Damp outside air that cools (or warms) to this temperature sets the humidity the goods there see.
Parameter DOCKTEMPC = 13;

/// Estimated dock-zone relative humidity (%) above which cookies start to go stale and
/// candy canes get sticky. Raise an issue when it is reached.
Parameter HUMIDITYTHRESHOLD = 65;

/// Estimated dock-zone relative humidity (%) that makes a damp spell severe.
Parameter HUMIDITYSEVERE = 80;

/// A damp spell must last at least this many consecutive hours before we raise an issue.
Parameter HUMIDITYMINHOURS = 3;

/// Weather mode.
///  "demo": replay of real Open-Meteo history (8-14 Dec 2020, re-dated to 2026) with the clock at
///          DEMOCLOCK, so the weather lines up with the dataset's as-of date (the default).
///  "live": today's real Open-Meteo forecast (falls back to the recorded file when offline).
///          The stock and order data stay at their as-of date.
Parameter WEATHERMODE = "demo";

/// The demo clock: Friday 11 Dec 2026, 07:00 at the warehouse (local time).
Parameter DEMOCLOCK = "2026-12-11T07:00";

/// Demo replay file (see the description inside it).
Parameter DEMOWEATHERFILE = "/home/irisowner/crunchco/data/weather/open-meteo-harrisburg-dec2020-replay.json";

/// Recorded Open-Meteo response used offline and in tests.
Parameter WEATHERFILE = "/home/irisowner/crunchco/data/weather/open-meteo-harrisburg-recorded.json";

/// How many hours ahead of the latest reading we look for damp spells.
Parameter HUMIDITYHORIZONHOURS = 48;

/// "demo" or "live".
ClassMethod WeatherMode() As %String
{
    set m = $zconvert(..Get("weatherMode"), "L")
    quit $select(m = "live": "live", 1: "demo")
}

/// Weather readings and issues belong to one of two worlds: "demo" or "live" (live + recorded).
ClassMethod WeatherWorld(source As %String) As %String
{
    quit $select(source = "demo": "demo", 1: "live")
}

/// Returns the configured value for key, or the class parameter default.
ClassMethod Get(key As %String) As %String
{
    set default = $parameter($classname(), $zconvert(key, "U"))
    quit $get(^CrunchCo.Config(key), default)
}

ClassMethod Set(key As %String, value As %String) As %Status
{
    if '##class(%Dictionary.CompiledParameter).%ExistsId($classname()_"||"_$zconvert(key, "U")) {
        quit $$$ERROR($$$GeneralError, "Unknown setting: "_key)
    }
    set ^CrunchCo.Config(key) = value
    quit $$$OK
}

/// The business "today" as a $horolog day number.
ClassMethod AsOfH() As %Integer
{
    set v = ..Get("asOf")
    if $zconvert(v, "L") = "live" quit +$horolog
    set h = $zdateh(v, 3, , , , , , , "")
    quit $select(h = "": $zdateh(..#ASOF, 3), 1: h)
}

/// The business "today" as an ODBC date (YYYY-MM-DD).
ClassMethod AsOf() As %String
{
    quit $zdate(..AsOfH(), 3)
}

/// First expiration date that is still shippable: AsOf + MinShelfDays.
ClassMethod ShipCutoff() As %String
{
    quit $zdate(..AsOfH() + ..Get("minShelfDays"), 3)
}

}
