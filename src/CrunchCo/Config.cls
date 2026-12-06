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

/// Weather source: "live" (Open-Meteo, falls back to the recorded file when offline) or "recorded".
Parameter WEATHERSOURCE = "live";

/// Recorded Open-Meteo response used offline and in tests.
Parameter WEATHERFILE = "/home/irisowner/crunchco/data/weather/open-meteo-harrisburg-recorded.json";

/// How many hours ahead of the latest reading we look for damp spells.
Parameter HUMIDITYHORIZONHOURS = 48;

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
