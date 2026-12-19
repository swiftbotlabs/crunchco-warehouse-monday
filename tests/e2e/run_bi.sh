#!/usr/bin/env bash
# One command: browser end-to-end test of the external BI report (Apache Superset, `docker compose --profile bi`).
#   tests/e2e/run_bi.sh [SUPERSET] [APP]   defaults http://127.0.0.1:8088 and http://127.0.0.1:52773
# Same Playwright venv as run.sh (tests/e2e/.venv). Output also goes to tests/e2e/last-run-bi.txt.
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
venv="${E2E_VENV:-$here/.venv}"
if [ ! -x "$venv/bin/python" ]; then
  python3 -m venv "$venv"
  "$venv/bin/pip" install -q -r "$here/requirements.txt"
fi
[ -n "${PW_CHANNEL:-}" ] || "$venv/bin/python" -m playwright install chromium
"$venv/bin/python" -u "$here/bi_dashboard_e2e.py" "${1:-http://127.0.0.1:8088}" --app "${2:-http://127.0.0.1:52773}" \
  --out "$here/out" | tee "$here/last-run-bi.txt"
