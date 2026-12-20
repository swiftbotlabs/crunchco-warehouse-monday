#!/usr/bin/env bash
# Tableau report data: export the two BI views (CrunchCo_BI.WhomToCall, CrunchCo_BI.SupplierShipment) from the running
# app to CSV files, for Tableau Public (its web editor cannot open a live connection to a server on your machine;
# with Tableau Desktop you can instead connect live over ODBC/JDBC with the read-only login bireader, README section 8).
# Usage: scripts/tableau-extract.sh [out_dir]     (default bi/tableau). Env: CONTAINER (default crunchco), ENGINE
# (docker or podman, found automatically). Exits non-zero if a view is empty or a file is missing.
set -euo pipefail
OUT="${1:-bi/tableau}"
C="${CONTAINER:-crunchco}"
ENGINE="${ENGINE:-$(command -v docker >/dev/null 2>&1 && echo docker || echo podman)}"
mkdir -p "$OUT"
TMP=/tmp/crunchco-tableau
"$ENGINE" exec "$C" rm -rf "$TMP"
"$ENGINE" exec -i "$C" iris session IRIS -U SC >/dev/null <<OS
set dir="$TMP/" do ##class(%File).CreateDirectoryChain(dir)
for v="WhomToCall","SupplierShipment" { set st=##class(%SQL.Statement).%New(), st.%SelectMode=1, sc=st.%Prepare("SELECT * FROM CrunchCo_BI."_v) if 'sc { write "PREPARE FAIL ",v,! continue } set rs=st.%Execute(), md=rs.%GetMetadata(), n=md.columns.Count(), f=##class(%Stream.FileCharacter).%New(), f.TranslateTable="UTF8" do f.LinkToFile(dir_v_".csv") set l="" for i=1:1:n { set l=l_\$select(i>1:",",1:"")_md.columns.GetAt(i).colName } do f.WriteLine(l) while rs.%Next() { set l="" for i=1:1:n { set x=rs.%GetData(i) set:(x[",")!(x["""") x=""""_\$replace(x,"""","""""")_"""" set l=l_\$select(i>1:",",1:"")_x } do f.WriteLine(l) } do f.%Save() }
halt
OS
for v in WhomToCall SupplierShipment; do
  "$ENGINE" cp "$C:$TMP/$v.csv" "$OUT/$v.csv"
  rows=$(($(wc -l < "$OUT/$v.csv") - 1))
  [ "$rows" -gt 0 ] || { echo "FAIL: $v.csv has no rows"; exit 1; }
  echo "$OUT/$v.csv: $rows rows"
done
