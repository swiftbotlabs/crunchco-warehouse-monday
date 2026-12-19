"""Import the committed Warehouse Monday report (bi/report: database connection, datasets, charts, dashboard)
into Superset with Superset's own importer, overwriting what is there, so the committed export is what you see,
then set the connection from BI_IRIS_URI (the importer does not change a connection that already exists).

The export keeps the IRIS password masked; the connection string comes from BI_IRIS_URI at start
(docker-compose.yml builds it from BI_PASSWORD). The zip with the real password lives only for the import.
"""
import json
import os
import pathlib
import re
import subprocess
import sys
import zipfile

SRC = pathlib.Path(os.environ.get("BI_REPORT_DIR", "/app/bi/report"))
HOME = pathlib.Path(os.environ.get("SUPERSET_HOME", "/app/superset_home"))
URI = os.environ.get("BI_IRIS_URI", "")

if not (SRC / "metadata.yaml").is_file():
    print("import_report: no report in %s, nothing to import" % SRC, flush=True)
    sys.exit(0)
if not re.fullmatch(r"iris://[A-Za-z0-9_]{1,64}:[^@\s/]{1,128}@[A-Za-z0-9_.-]{1,128}:\d{1,5}/[A-Za-z0-9_%]{1,64}(\?[A-Za-z0-9_=&]{0,200})?", URI):
    sys.exit("import_report: BI_IRIS_URI is missing or not an iris://user:password@host:port/NAMESPACE URI")

files = sorted(p for p in SRC.rglob("*.yaml") if p.is_file() and not p.is_symlink())
if not any(p.parent.name == "dashboards" for p in files) or not any(p.parent.name == "databases" for p in files):
    sys.exit("import_report: %s has no dashboard or no database file" % SRC)
out = HOME / "report-import.zip"
names = []
try:
    with zipfile.ZipFile(out, "w") as z:
        for p in files:
            text = p.read_text(encoding="utf-8")
            if p.parent.name == "databases":
                text, n = re.subn(r"^sqlalchemy_uri: .*$", "sqlalchemy_uri: " + json.dumps(URI), text, flags=re.M)
                if n != 1:
                    sys.exit("import_report: %s has no sqlalchemy_uri line" % p.name)
                names += re.findall(r"^database_name: (.+)$", text, flags=re.M)
            z.writestr("report/" + p.relative_to(SRC).as_posix(), text)
    os.chmod(out, 0o600)
    r = subprocess.run(["superset", "import-dashboards", "--path", str(out), "--username", "admin"])
finally:
    out.unlink(missing_ok=True)
print("import_report: %d files, superset import-dashboards exit code %d" % (len(files), r.returncode), flush=True)
if r.returncode:
    sys.exit(r.returncode)
# the importer leaves a connection that already exists as it was, so a changed BI_IRIS_URI (another password or
# host) is set here; Superset stores it encrypted with its secret key
for name in names:
    u = subprocess.run(["superset", "set-database-uri", "--skip_create", "-d", name.strip().strip("'\""), "-u", URI],
                       stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    print("import_report: connection of %r set from BI_IRIS_URI, exit code %d" % (name.strip().strip("'\""), u.returncode), flush=True)
    if u.returncode:
        sys.exit(u.returncode)
if not names:
    sys.exit("import_report: no database_name in the database file")
