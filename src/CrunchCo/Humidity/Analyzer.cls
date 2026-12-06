/// Humidity logic, written in Embedded Python:
///  - parse an Open-Meteo hourly response and upsert CrunchCo.Data.HumidityReading rows;
///  - estimate the dock-zone humidity from the outdoor dew point (Magnus formula);
///  - find damp spells (dock RH >= threshold for >= N consecutive hours) in the forecast window.
///
/// Why dew point and not outdoor RH: in December, outdoor RH is above 85% most nights even when
/// the air is dry in absolute terms (cold air holds little water). What spoils cookies and candy
/// is the moisture content of the air leaking into the dock zone, i.e. its dew point compared with
/// the dock temperature. Dock RH = 100 * e_s(dew point) / e_s(dock temperature), capped at 100.
Class CrunchCo.Humidity.Analyzer
{

/// Largest weather payload we accept (characters).
Parameter MAXPAYLOAD = 2000000;

/// Saturation vapour pressure in hPa (Magnus, WMO constants).
ClassMethod SatVP(tempC As %Float) As %Float [ Language = python ]
{
import math
return 6.112 * math.exp(17.62 * tempC / (243.12 + tempC))
}

/// Estimated RH (%) of outside air with dew point dewC once it reaches dockC.
ClassMethod DockRH(dewC As %Float, dockC As %Float) As %Float [ Language = python ]
{
import math
es = lambda t: 6.112 * math.exp(17.62 * t / (243.12 + t))
return round(min(100.0, 100.0 * es(float(dewC)) / es(float(dockC))), 1)
}

/// Store an Open-Meteo hourly JSON payload. fetchedAt is local time "YYYY-MM-DDTHH:MM".
/// Returns a JSON summary {"stored":n,"forecastHours":n,"from":...,"to":...}.
ClassMethod StorePayload(payload As %String, locationId As %String, source As %String, fetchedAt As %String, dockC As %Float, maxLen As %Integer = 2000000) As %String [ Language = python ]
{
import json, re, iris
if len(payload) > maxLen:
    raise ValueError("weather payload too large")
if source not in ("live", "recorded", "demo"):
    raise ValueError("bad source")
if not re.match(r"^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}$", fetchedAt or ""):
    raise ValueError("bad fetchedAt")
data = json.loads(payload)
h = data.get("hourly") if isinstance(data, dict) else None
if not isinstance(h, dict) or not isinstance(h.get("time"), list):
    raise ValueError("payload has no hourly.time array")
times = h["time"]
if len(times) > 24 * 31:
    raise ValueError("too many hours")
def col(name):
    v = h.get(name) or []
    return v if isinstance(v, list) and len(v) == len(times) else [None] * len(times)
temp, rh, dew, pr = col("temperature_2m"), col("relative_humidity_2m"), col("dew_point_2m"), col("precipitation")
analyzer = iris.cls("CrunchCo.Humidity.Analyzer")
ins = iris.sql.prepare("INSERT OR UPDATE CrunchCo_Data.HumidityReading (uid, locationId, readingTime, outdoorTempC, outdoorRH, dewPointC, precipitationMm, dockRH, isForecast, source, fetchedAt) VALUES (?,?,?,?,?,?,?,?,?,?,?)")
stored = fc = 0
for i, t in enumerate(times):
    if not isinstance(t, str) or not re.match(r"^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}$", t):
        continue
    d = dew[i]
    if not isinstance(d, (int, float)):
        continue
    dock = analyzer.DockRH(float(d), float(dockC))
    fut = 1 if t > fetchedAt else 0
    fc += fut
    ins.execute(locationId + "|" + source + "|" + t, locationId, t.replace("T", " ") + ":00",
                temp[i], rh[i], d, pr[i] if isinstance(pr[i], (int, float)) else 0, dock, fut, source,
                fetchedAt.replace("T", " ") + ":00")
    stored += 1
return json.dumps({"stored": stored, "forecastHours": fc, "from": times[0] if times else None, "to": times[-1] if times else None})
}

/// Damp spells in readings at or after fromTs (ODBC timestamp) for a location, from one source
/// (demo, live or recorded; "" = any). Returns a JSON array of {start,end,hours,peakDockRH,maxDewPointC,severity}.
ClassMethod FindSpells(locationId As %String, fromTs As %String, threshold As %Float, severe As %Float, minHours As %Integer, source As %String = "") As %String [ Language = python ]
{
import json, iris
if source:
    rs = iris.sql.exec("SELECT readingTime, dockRH, dewPointC FROM CrunchCo_Data.HumidityReading WHERE locationId = ? AND readingTime >= ? AND source = ? ORDER BY readingTime", locationId, fromTs, source)
else:
    rs = iris.sql.exec("SELECT readingTime, dockRH, dewPointC FROM CrunchCo_Data.HumidityReading WHERE locationId = ? AND readingTime >= ? ORDER BY readingTime", locationId, fromTs)
spells, cur = [], None
def close(c):
    if c and c["hours"] >= minHours:
        c["severity"] = 3 if c["peakDockRH"] >= severe else 2
        spells.append(c)
prev = None
for t, dock, dew in rs:
    if t == prev:      # one reading per hour (guards against duplicate rows)
        continue
    prev = t
    dock = float(dock or 0)
    if dock >= threshold:
        if cur is None:
            cur = {"start": str(t), "end": str(t), "hours": 0, "peakDockRH": 0, "maxDewPointC": -99}
        cur["end"] = str(t)
        cur["hours"] += 1
        cur["peakDockRH"] = max(cur["peakDockRH"], round(dock))
        cur["maxDewPointC"] = max(cur["maxDewPointC"], float(dew or -99))
    else:
        close(cur); cur = None
close(cur)
return json.dumps(spells)
}

}
