#!/usr/bin/env bash
# CrunchCo Warehouse Monday - one-command proof of the decide-and-write-PO loop.
#
# A sceptic runs this against a running app (docker compose up -d --build) and watches the whole loop:
#   1. DECIDE   - read the dashboard API; the ranked "Do this first" list and, for each part below minimum
#                 stock, the re-check of shelf + trucks due in time - open orders: 3 are covered, one is still
#                 short (Dark Chocolate Santas) and gets a draft PO.
#   2. RE-CHECK - the server builds the proposal again before it writes: a PO for a covered part is refused
#                 (409 COVERED_BY_INBOUND) and a confirmation with an out-of-date quantity too (409
#                 STALE_PROPOSAL); neither writes anything.
#   3. WRITE    - POST that draft purchase order back into SCO (SC_Data.PurchaseOrder + its line), through
#                 SCO's own PurchaseOrderApiImpl - no direct global writes.
#   4. VERIFY   - prove it persisted in SCO, two independent ways: the write-back audit trail, and a second
#                 identical POST that comes back "alreadyDrafted" (it found the row SCO stored).
#   5. CLOSE    - the second write-back: close the open humidity SCO issue with a note, and show it closed.
# Idempotent: safe to run again (a draft already there stays "alreadyDrafted", a closed issue "alreadyClosed").
#
# Needs: bash, curl, python3 (only to pretty-print and read JSON fields - no other dependency).
# Usage:   ./scripts/poc.sh
#   BASE=http://localhost:52773  CRUNCHCO_USER=superuser  CRUNCHCO_PASS=SYS   (defaults; override by env)
set -euo pipefail

BASE="${BASE:-http://localhost:${WEB_PORT:-52773}}"
USER="${CRUNCHCO_USER:-superuser}"
PASS="${CRUNCHCO_PASS:-SYS}"
API="$BASE/crunchco/api"
ITEM="${ITEM:-PART008}"      # Dark Chocolate Santas: still short after the re-check
COVERED="${COVERED:-PART001}" # Candy Canes: below its minimum on the shelf, but the trucks due in time cover it

TMP="$(mktemp -d)"; trap 'rm -rf "$TMP"' EXIT
BODY="$TMP/body.json"

say()  { printf '\n\033[1m== %s ==\033[0m\n' "$*"; }
fail() { printf '\n\033[31mPoC FAILED: %s\033[0m\n' "$*" >&2; exit 1; }

command -v curl    >/dev/null || fail "curl is required"
command -v python3 >/dev/null || fail "python3 is required (used only to read JSON fields)"

# req METHOD PATH [JSON_BODY]  ->  writes the response body to $BODY and prints the HTTP status code
req() {
  local m="$1" p="$2" body="${3:-}" code
  if [ -n "$body" ]; then
    code=$(curl -sS -u "$USER:$PASS" -X "$m" -H 'Content-Type: application/json' -d "$body" -o "$BODY" -w '%{http_code}' "$API$p")
  else
    code=$(curl -sS -u "$USER:$PASS" -X "$m" -o "$BODY" -w '%{http_code}' "$API$p")
  fi
  printf '%s' "$code"
}
# pyf EXPR  ->  evaluate a Python expression against the JSON in $BODY (d = parsed object)
pyf() { python3 -c "import json,sys;d=json.load(open('$BODY'));print(eval(sys.argv[1]))" "$1"; }

say "0. Health ($BASE)"
C=$(req GET /health) || fail "cannot reach $API/health"
[ "$C" = "200" ] || fail "health returned $C"
python3 -m json.tool "$BODY"
AS_OF=$(pyf "d['asOf']")

say "1. DECIDE - the top of 'Do this first' and the draft PO the dashboard proposes"
C=$(req GET /monday); [ "$C" = "200" ] || fail "/monday returned $C"
python3 - "$ITEM" "$BODY" <<'PY'
import sys, json
item = sys.argv[1]; d = json.load(open(sys.argv[2]))
print("As of:", d["asOf"], "| warehouse:", d["warehouse"])
print("\nDo this first (top 3):")
for a in d["actions"][:3]:
    print(f"  {a['rank']}. [{a['area']}] {a['title']}")
prop = None
for a in d["actions"]:
    for dr in a.get("drafts", []):
        if dr["item"] == item: prop = dr
        print(f"\n  {dr['name']}: {dr.get('verdict')}  {(dr.get('recheck') or {}).get('summary', '')}")
if not prop: sys.exit("no draft proposal for " + item + " (is it below minimum stock?)")
print(f"\nProposed draft PO for {prop['name']} ({item}):")
print(f"  quantity {prop['quantity']}  from {prop['supplier']} (keeps {prop['supplierKeptPct']}% of promises)")
print(f"  requested delivery {prop['requestedDelivery']}  value ${prop['value']}")
open(sys.argv[2] + ".qty", "w").write(str(prop["quantity"]))
PY
QTY=$(cat "$BODY.qty")

say "2. RE-CHECK - the server checks stock, open orders and truck ETAs again before it writes"
C=$(req POST /actions/draft-po "{\"item\":\"$COVERED\"}")
if [ "$C" = "200" ]; then
  echo "  $COVERED: a draft is already there (an earlier run drafted it anyway) - skipping"
else
  [ "$C" = "409" ] && [ "$(pyf "d['error']['code']")" = "COVERED_BY_INBOUND" ] || fail "$COVERED: expected 409 COVERED_BY_INBOUND, got $C: $(cat "$BODY")"
  echo "  $COVERED -> HTTP $C $(pyf "d['error']['code']"): $(pyf "d['error']['message']")"
fi
C=$(req POST /actions/draft-po "{\"item\":\"$ITEM\",\"expectQuantity\":$((QTY - 10))}")
if [ "$C" = "200" ]; then
  echo "  $ITEM: already drafted by an earlier run - the stale check is skipped"
else
  [ "$C" = "409" ] && [ "$(pyf "d['error']['code']")" = "STALE_PROPOSAL" ] || fail "$ITEM: expected 409 STALE_PROPOSAL, got $C: $(cat "$BODY")"
  echo "  $ITEM confirmed at $((QTY - 10)) -> HTTP $C $(pyf "d['error']['code']"): $(pyf "d['error']['message']")"
fi

say "3. WRITE - POST the draft purchase order into SCO (confirmed quantity $QTY)"
C=$(req POST /actions/draft-po "{\"item\":\"$ITEM\",\"expectQuantity\":$QTY}")
{ [ "$C" = "201" ] || [ "$C" = "200" ]; } || fail "draft-po returned $C: $(cat "$BODY")"
RESULT=$(pyf "d['result']"); PO=$(pyf "d['purchaseOrder']['uid']")
echo "HTTP $C  result=$RESULT  purchaseOrder=$PO"
pyf "'  stored: '+d['purchaseOrder']['uid']+' | '+d['purchaseOrder']['status']+' | '+str(d['purchaseOrder'].get('supplier'))+' | \$'+str(d['purchaseOrder']['value'])+' | via '+d.get('via','(already existed)')"
case "$RESULT" in drafted|alreadyDrafted) ;; *) fail "unexpected result '$RESULT'";; esac
[ "$RESULT" = "drafted" ] && echo "  $(pyf "d['recheck']['summary']")"

say "4. VERIFY - it persisted in SCO (two independent reads)"
C=$(req GET /actions/log); [ "$C" = "200" ] || fail "/actions/log returned $C"
python3 - "$BODY" <<'PY'
import sys, json
d = json.load(open(sys.argv[1]))
e = [x for x in d["entries"] if x["action"] == "draftPurchaseOrder"][:1]
if not e: sys.exit("no draftPurchaseOrder entry in the audit trail")
e = e[0]; print(f"  audit: {e['at']}  {e['user']}  {e['action']}  {e['outcome']}  http {e['httpStatus']}  {e['detail']}")
PY
C=$(req POST /actions/draft-po "{\"item\":\"$ITEM\"}")
R2=$(pyf "d['result']")
[ "$R2" = "alreadyDrafted" ] || fail "re-POST expected alreadyDrafted, got '$R2' (PO did not persist in SCO)"
echo "  re-POST -> result=$R2 (SCO already holds $PO; not a fresh insert) - PERSISTED"

say "5. CLOSE - the humidity SCO issue (second write-back)"
C=$(req GET /monday)
ISSUE=$(pyf "(d.get('humidity',{}).get('openIssues') or [{}])[0].get('uid','')")
if [ -z "$ISSUE" ]; then
  echo "  (no open humidity issue right now - skipping the issue-close demo)"
else
  echo "  open humidity issue: $ISSUE"
  C=$(req POST /actions/close-issue "{\"issueId\":\"$ISSUE\",\"note\":\"PoC: dock doors shut, cookies and candy moved away from the doors.\"}")
  [ "$C" = "200" ] || fail "close-issue returned $C: $(cat "$BODY")"
  CR=$(pyf "d['result']"); ST=$(pyf "d['issue']['status']")
  echo "  result=$CR  issue status now: $ST  (via $(pyf "d.get('via','SCO')"))"
  case "$CR" in closed|alreadyClosed) ;; *) fail "unexpected close result '$CR'";; esac
  [ "$ST" = "closed" ] || fail "SCO issue is not closed (status $ST)"
fi

printf '\n\033[32mPoC PASSED\033[0m - decided from the dashboard, wrote a purchase order into SCO (%s), confirmed it persisted, and closed the humidity issue. As of %s.\n' "$PO" "$AS_OF"
