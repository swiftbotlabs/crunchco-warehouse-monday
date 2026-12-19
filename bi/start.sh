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
# say plainly when IRIS can't be reached (the dashboard would only show errors); Superset starts anyway
python - <<'PY' || true
import os, re, socket
m = re.match(r"iris://[^@]*@([^:/]+):(\d+)/", os.environ.get("BI_IRIS_URI", ""))
if not m:
    print("WARNING: BI_IRIS_URI is not set or not iris://user:password@host:port/NAMESPACE")
else:
    try:
        socket.create_connection((m.group(1), int(m.group(2))), 5).close()
        print("IRIS reachable at %s:%s" % m.groups())
    except OSError as e:
        print("WARNING: IRIS not reachable at %s:%s (%s). With Podman, service names resolve through aardvark-dns; "
              "without it, set BI_IRIS_HOST to the crunchco container's IP address (README, Run it)." % (m.group(1), m.group(2), e))
PY
exec /usr/bin/run-server.sh
