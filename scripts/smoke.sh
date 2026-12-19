#!/usr/bin/env bash
# HTTP smoke test of a running CrunchCo container. Exits non-zero on the first failed check.
#   BASE=http://127.0.0.1:52773 IRIS_USER=superuser IRIS_PASS=SYS scripts/smoke.sh
set -euo pipefail
BASE="${BASE:-http://127.0.0.1:52773}"
AUTH="${IRIS_USER:-superuser}:${IRIS_PASS:-SYS}"
API="$BASE/crunchco/api"
pass=0
fail() { echo "FAIL: $*" >&2; exit 1; }
ok() { pass=$((pass+1)); echo "ok   $*"; }

# check <expected status> <url> [python expression on the JSON body `j`] [curl args...]
check() {
  local want="$1" url="$2" expr="${3:-}"; shift 3 || shift $#
  local body code
  body="$(mktemp)"
  code="$(curl -sS -m 30 -o "$body" -w '%{http_code}' "$@" "$url")" || { rm -f "$body"; fail "curl $url"; }
  [ "$code" = "$want" ] || { head -c 300 "$body" >&2; rm -f "$body"; fail "$url -> HTTP $code, want $want"; }
  if [ -n "$expr" ]; then
    python3 -c 'import json,sys; j=json.load(open(sys.argv[1])); sys.exit(0 if eval(sys.argv[2]) else 1)' "$body" "$expr" \
      || { head -c 300 "$body" >&2; rm -f "$body"; fail "$url: $expr"; }
  fi
  rm -f "$body"
  ok "$want $url ${expr:+[$expr]}"
}

check 200 "$API/health" 'j["status"]=="ok"' -u "$AUTH"
check 401 "$API/lots/next/PART003" '' 
check 200 "$API/lots/next/PART003" 'j["lot"]["expirationDate"]>="2027-01-01" and j["skipped"]["tooSoon"]["lots"]>0' -u "$AUTH"
check 200 "$API/lots/next?item=part003" 'j["item"]["id"]=="PART003"' -u "$AUTH"
check 404 "$API/lots/next/NOPE123" 'j["error"]["code"]=="ITEM_NOT_FOUND"' -u "$AUTH"
check 404 "$API/lots/next/PROD001" 'j["error"]["code"]=="NO_STOCK" and len(j["error"]["details"]["components"])>0' -u "$AUTH"
check 404 "$API/lots/next/PART003?asOf=2029-01-01" 'j["error"]["code"]=="NO_SHIPPABLE_LOT"' -u "$AUTH"
check 400 "$API/lots/next/PART003?asOf=2027-02-30" 'j["error"]["code"]=="BAD_DATE"' -u "$AUTH"
check 400 "$API/lots/next/PART003?minDays=999" 'j["error"]["code"]=="BAD_MIN_DAYS"' -u "$AUTH"
check 400 "$API/lots/next/bad%20id" 'j["error"]["code"]=="BAD_ITEM"' -u "$AUTH"
check 200 "$API/monday" 'len(j["actions"])>=3 and len(j["kpis"])>=5 and all(k.get("value") is not None for k in j["kpis"])' -u "$AUTH"
check 200 "$API/monday" 'j["humidity"]["mode"] in ("demo","live") and (j["humidity"]["mode"]!="demo" or j["humidity"]["fetchedAt"]=="2026-12-11T07:00")' -u "$AUTH"
check 200 "$API/monday" '"groups" in j["integration"] and any(k["name"]=="IntegrationErrors" for k in j["kpis"])' -u "$AUTH"
# what waiting costs: every "Do this first" entry has units, a money figure (or an explicit null), a deadline and its arithmetic
check 200 "$API/monday" 'all(a.get("cost") and "error" not in a["cost"] and a["cost"]["units"]>=0 and len(a["cost"]["math"])>0 and "usd" in a["cost"] for a in j["actions"])' -u "$AUTH"
# late-truck reconciliation on the dashboard (README "How we count late trucks"): 27=19+8, 23=19+4
check 200 "$API/monday" 'j["lateTrucks"]=={"pastNeedDate":27,"pastPromise":23,"both":19,"needOnly":8,"promiseOnly":4} and j["lateTrucks"]["pastNeedDate"]==j["lateTrucks"]["both"]+j["lateTrucks"]["needOnly"] and j["lateTrucks"]["pastPromise"]==j["lateTrucks"]["both"]+j["lateTrucks"]["promiseOnly"]' -u "$AUTH"
# shortage outlook (README section 9): headline totals, and every at-risk order is short and tied to a truck
check 200 "$API/outlook" 'j["summary"]["ordersWaiting"]==362 and j["summary"]["stores"]==10 and len(j["skus"])==3 and {s["part"] for s in j["skus"]}=={"PART001","PART004","PART008"}' -u "$AUTH"
check 200 "$API/outlook" 'all(s["openOrderDemand"]>s["onHand"] for s in j["skus"]) and bool(j["orders"]) and all(o["shortParts"] and o["shortParts"][0]["waitingOnTruck"] for o in j["orders"])' -u "$AUTH"
check 400 "$API/humidity/refresh?mode=bogus" 'j["error"]["code"]=="BAD_MODE"' -u "$AUTH" -X POST
# supplier on-time delivery, both definitions, through SCO's own KPI API
KPI="$BASE/api/SC/scbi/v1/kpi/values"
check 200 "$KPI/SupplierOnTimeDelivery" 'j["values"][0]["details"]["rawValue"]==994 and j["values"][0]["details"]["baseValue"]==1667' -u "$AUTH"
check 200 "$KPI/SupplierNeedDateMet" 'j["values"][0]["details"]["rawValue"]==1381 and j["values"][0]["details"]["baseValue"]==1667' -u "$AUTH"
check 200 "$KPI/SupplierOnTimeDelivery?expandDimension=week" 'sum(v["details"]["rawValue"] for v in j["values"])==994' -u "$AUTH"
# write-back from "Do this first" (these checks change nothing: every one is refused before SCO is called)
check 200 "$API/monday" 'any(a.get("act") or a.get("drafts") for a in j["actions"])' -u "$AUTH"
check 401 "$API/actions/close-issue" '' -X POST -H 'Content-Type: application/json' -d '{"issueId":"X","note":"n"}'
check 415 "$API/actions/close-issue" 'j["error"]["code"]=="UNSUPPORTED_MEDIA_TYPE"' -u "$AUTH" -X POST -H 'Content-Type: text/plain' -d '{"issueId":"X","note":"n"}'
check 403 "$API/actions/close-issue" 'j["error"]["code"]=="CROSS_ORIGIN"' -u "$AUTH" -X POST -H 'Content-Type: application/json' -H 'Origin: http://evil.example' -d '{"issueId":"X","note":"n"}'
check 404 "$API/actions/close-issue" 'j["error"]["code"]=="ISSUE_NOT_FOUND"' -u "$AUTH" -X POST -H 'Content-Type: application/json' -d '{"issueId":"SMOKE-NO-SUCH-ISSUE","note":"smoke test"}'
check 409 "$API/actions/draft-po" 'j["error"]["code"]=="NOT_SHORT"' -u "$AUTH" -X POST -H 'Content-Type: application/json' -d '{"item":"PART003"}'
check 200 "$API/actions/log" 'any(e["target"]=="SMOKE-NO-SUCH-ISSUE" and e["httpStatus"]==404 for e in j["entries"])' -u "$AUTH"
check 200 "$BASE/crunchco/index.html" ''
# the read-only login for external BI tools (README section 8) gets nothing over HTTP: not our API, not SCO's
BI="${BI_USER:-bireader}:${BI_PASSWORD:-bireader}"
check 403 "$API/monday" 'j["error"]["code"]=="BI_READER_ONLY"' -u "$BI"
check 403 "$API/outlook" 'j["error"]["code"]=="BI_READER_ONLY"' -u "$BI"
check 403 "$BASE/api/SC/scdata/v1/issues" '' -u "$BI"
echo "SMOKE PASSED: $pass checks"
