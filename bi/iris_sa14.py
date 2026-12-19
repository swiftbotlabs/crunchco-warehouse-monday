"""Five small adjustments to sqlalchemy-iris 0.19.1 for Superset 6.1.0, registered for iris:// URIs in
superset_config.py:
1. Superset ships SQLAlchemy 1.4, which asks the dialect class for dbapi(); sqlalchemy-iris only implements the
   SQLAlchemy 2.0 hook import_dbapi(). dbapi() returns the same module.
2. On every connection the dialect reads the server version with a Native API class method call, which needs the
   %Native_ClassExecution resource: that would let a login run any class method, so the read-only BI login does
   not have it. The version is read with SELECT $ZVERSION instead (plain SQL).
3. The dialect decides whether it may read %Dictionary from the return value of a %CHECKPRIV statement, which
   this driver does not report, so a login without that access gets "Privilege violation" on every column
   reflection. It is tested with a real query instead.
4. With a row limit, the compiler drops the ORDER BY (its order_by_clause() only writes one when there is no
   limit), so "top 100 by rank" came back in any order. Superset compiles on an engine that has not connected
   yet, so it gets the dialect's TOP n form. Now a top-level query always keeps its ORDER BY, and so does a
   TOP n subquery; other subqueries compile as before (IRIS refuses ORDER BY in them).
5. create_connect_args() passes the URI's host as "host", but the dialect's connect() reads "hostname" and falls
   back to "localhost", so every connection went to localhost whatever the URI said. It now gets "hostname"."""
import re

from sqlalchemy_iris.base import IRISCompiler as _BaseCompiler
from sqlalchemy_iris.base import IRISDialect as _BaseDialect
from sqlalchemy_iris.intersystems import IRISDialect_intersystems
from sqlalchemy_iris.intersystems import dbapi as _dbapi


class IRISCompiler(_BaseCompiler):
    def order_by_clause(self, select, **kw):
        order_by = self.process(select._order_by_clause, **kw)
        if not order_by:
            return ""
        if not self.is_subquery():
            return " ORDER BY " + order_by
        if not self.dialect.supports_modern_pagination and select._has_row_limiting_clause and self._use_top(select):
            return " ORDER BY " + order_by  # SELECT TOP n ... ORDER BY is valid in an IRIS subquery
        return super().order_by_clause(select, **kw)


class IRISDialect(IRISDialect_intersystems):
    statement_compiler = IRISCompiler
    supports_statement_cache = False  # the base compiler edits statements while compiling; SQLAlchemy 1.4 asks to say so

    def create_connect_args(self, url):
        args, opts = super().create_connect_args(url)
        opts["hostname"] = opts.get("host") or "localhost"  # what connect() reads
        return args, opts

    @classmethod
    def dbapi(cls, **kwargs):
        return _dbapi

    def on_connect(self):
        base = _BaseDialect.on_connect(self)        # the base checks (vector support, dictionary access), no Native API

        def on_connect(conn):
            if base is not None:
                base(conn)
            with conn.cursor() as cursor:
                cursor.execute("SELECT $ZVERSION")
                zv = str(cursor.fetchone()[0])
            m = re.search(r"\b(20\d\d)\.(\d+)(?:\.(\d+))?", zv)
            self.server_version = tuple(int(x) for x in m.groups() if x) if m else (0,)
            try:
                with conn.cursor() as cursor:
                    cursor.execute("SELECT TOP 1 1 FROM %Dictionary.PropertyDefinition")
                    cursor.fetchall()
                self._dictionary_access = True
            except Exception:
                self._dictionary_access = False

        return on_connect
