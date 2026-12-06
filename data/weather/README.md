# Weather datasets for the CrunchCo warehouse

Both files are inputs of the humidity alerts. They are wrapped Open-Meteo responses: a small header that says what the
data is, then `response` exactly as the API returned it (only the timestamps of the replay are re-dated).
Location: the CrunchCo distribution center in Harrisburg, PA (`LOC-WARE-001`, latitude 40.26407, longitude -76.79541).
Hourly fields: `temperature_2m` (°C), `relative_humidity_2m` (%), `dew_point_2m` (°C), `precipitation` (mm).

| File | Hours | What it is | Used in |
|------|-------|------------|---------|
| `open-meteo-harrisburg-dec2020-replay.json` | 168 (8-14 Dec) | Real hourly history for 8-14 December 2020 from the Open-Meteo Historical Weather API, re-dated by +6 years to 8-14 December 2026. Values are unchanged. 11 Dec 2020 was a Friday, like 11 Dec 2026. | demo mode (default): the weather around the contest's "today", with a damp spell on Sat 12 Dec 10:00 to Sun 13 Dec 10:00 (est. 77% dock RH) |
| `open-meteo-harrisburg-recorded.json` | 120 (4-8 Dec) | The live forecast as we recorded it on 2026-12-06 (2 past days, 3 forecast days). | live mode, when Open-Meteo cannot be reached |

How the replay was made: we downloaded 8-14 December of 2017-2025 from
`archive-api.open-meteo.com/v1/archive` (the request is in the file), computed the estimated dock humidity for each
hour, and picked 2020 because its damp spell starts inside the 48-hour window after the demo clock (in 2021 and 2024 the
spell was already under way at 07:00, so the alert could not warn ahead of time) (six of the nine
years had at least one damp spell that week). Then we added 6 years to each timestamp. The exact request URL and the original start
date are stored in the file (`request`, `originalStart`, `shiftYears`).

Licence: Open-Meteo data is CC BY 4.0 (https://open-meteo.com/). The historical data is based on ERA5 reanalysis from
the Copernicus Climate Change Service.
