"""Checks two fixes in iris_sa14.py: connections go to the host in the URI, and ordered, limited queries on
CrunchCo_BI.WhomToCall come back in order (compiled before and after the dialect has connected, so both the
TOP n and the LIMIT n forms). Exit 0 only if every check passes.
usage (in the BI container):  python /app/bi/check_order.py [IRIS_URI] [--base]
  IRIS_URI defaults to $BI_IRIS_URI; --base uses the unpatched sqlalchemy-iris code (positive control: it must
  fail)."""
import os
import sys
from sqlalchemy.dialects import registry
registry.register("iris", "iris_sa14", "IRISDialect")
import iris_sa14
from sqlalchemy import create_engine, table, column, select
from sqlalchemy.engine import make_url
if "--base" in sys.argv:
    iris_sa14.IRISDialect.statement_compiler = iris_sa14._BaseCompiler
    iris_sa14.IRISDialect.create_connect_args = iris_sa14.IRISDialect_intersystems.create_connect_args
URI = next((a for a in sys.argv[1:] if a.startswith("iris://")), os.environ.get("BI_IRIS_URI", ""))
if not URI:
    sys.exit("check_order: no IRIS URI (argument or BI_IRIS_URI)")
t = table("WhomToCall", column("CallRank"), column("Supplier"), schema="CrunchCo_BI")
cases = [
    ("desc limit 3", select(t.c.CallRank).order_by(t.c.CallRank.desc()).limit(3), [6, 5, 4]),
    ("asc limit 2 offset 2", select(t.c.CallRank).order_by(t.c.CallRank.asc()).limit(2).offset(2), [3, 4]),
    ("no limit desc", select(t.c.CallRank).order_by(t.c.CallRank.desc()), [6, 5, 4, 3, 2, 1]),
    ("top-2 subquery", select(select(t.c.CallRank).order_by(t.c.CallRank.desc()).limit(2).subquery()), None),
]
bad = checked = 0
_, opts = create_engine(URI).dialect.create_connect_args(make_url(URI))
checked += 1
if opts.get("hostname") != make_url(URI).host:
    bad += 1
print("%-4s connects to the URI's host: %s" % ("ok" if opts.get("hostname") == make_url(URI).host else "BAD", opts.get("hostname")))
for mode in ("before connect", "after connect"):
    e = create_engine(URI)
    if mode == "after connect":
        with e.connect():
            pass
    sqls = {n: str(q.compile(e, compile_kwargs={"literal_binds": True})) for n, q, _ in cases}
    top_mode = not e.dialect.supports_modern_pagination  # how it was compiled
    with e.connect() as c:
        for n, q, want in cases:
            got = [r[0] for r in c.exec_driver_sql(sqls[n])]
            if n == "top-2 subquery":
                want = [6, 5] if top_mode or "--base" in sys.argv else None
                if want is None:
                    continue
                got = sorted(got, reverse=True)
            checked += 1
            ok = got == want
            bad += not ok
            print("%-4s %-14s %-22s %s %s" % ("ok" if ok else "BAD", mode, n, got, "" if ok else "want %s | %s" % (want, " ".join(sqls[n].split()))))
print("ORDER CHECK", "PASSED" if checked and not bad else "FAILED", "%d checked, %d wrong" % (checked, bad))
sys.exit(0 if checked and not bad else 1)
