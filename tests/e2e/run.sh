#!/usr/bin/env bash
# One command: browser end-to-end test of the write-back path against a running Warehouse Monday container.
#   tests/e2e/run.sh [BASE]          BASE defaults to http://127.0.0.1:52773
# First run: creates tests/e2e/.venv with the pinned Playwright and downloads its Chromium
# (set PW_CHANNEL=chrome to use an installed Google Chrome instead). Output also goes to tests/e2e/last-run.txt.
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
venv="${E2E_VENV:-$here/.venv}"
if [ ! -x "$venv/bin/python" ]; then
  python3 -m venv "$venv"
  "$venv/bin/pip" install -q -r "$here/requirements.txt"
fi
[ -n "${PW_CHANNEL:-}" ] || "$venv/bin/python" -m playwright install chromium
"$venv/bin/python" -u "$here/writeback_e2e.py" "${1:-http://127.0.0.1:52773}" --out "$here/out" | tee "$here/last-run.txt"
