#!/bin/sh
# Superset for the Warehouse Monday BI report: first start creates the metadata database, the admin login and a
# random secret key, then imports the report (database connection, datasets, charts, dashboard); later starts
# re-import it, so the committed report is always what you see.
set -eu
H="${SUPERSET_HOME:-/app/superset_home}"
if [ ! -s "$H/secret_key" ] && [ -z "${SUPERSET_SECRET_KEY:-}" ]; then
  (umask 077 && python -c 'import secrets; print(secrets.token_urlsafe(48))' > "$H/secret_key")
fi
superset db upgrade
superset fab create-admin --username admin --firstname Sam --lastname Warehouse --email admin@localhost \
  --password "${BI_ADMIN_PASSWORD:-admin}" >/dev/null 2>&1 || true
superset init
python -u /app/bi/import_report.py
exec /usr/bin/run-server.sh
