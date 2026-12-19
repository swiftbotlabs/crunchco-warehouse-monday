"""Superset engine spec for InterSystems IRIS (iris:// URIs, sqlalchemy-iris). Installed into
superset/db_engine_specs/ by bi/Dockerfile; Superset 6.1.0 has none of its own.

Superset parses and re-writes SQL with sqlglot (to apply row limits, for example). With no spec, IRIS is a generic
engine whose parser can't read "SELECT TOP n", which is how the IRIS dialect writes a limit, so every dataset
fails. IRIS reads TOP n like T-SQL, so parsing uses sqlglot's T-SQL dialect with one change: identifiers are
written in double quotes, because IRIS has no [bracket] quoting. Every expression below round-trips through that
dialect unchanged and runs on IRIS 2026.1 (checked)."""
from datetime import datetime
from typing import Any, Optional

from sqlalchemy import types
from sqlglot.dialects.tsql import TSQL

from superset.constants import TimeGrain
from superset.db_engine_specs.base import BaseEngineSpec, LimitMethod
from superset.sql import parse as _parse


class IRISSqlglot(TSQL):
    class Tokenizer(TSQL.Tokenizer):
        IDENTIFIERS = ['"']


_parse.SQLGLOT_DIALECTS.setdefault("iris", IRISSqlglot)


class IRISEngineSpec(BaseEngineSpec):
    engine = "iris"
    engine_name = "InterSystems IRIS"
    limit_method = LimitMethod.FORCE_LIMIT
    allows_joins = True
    allows_subqueries = True

    _time_grain_expressions = {
        None: "{col}",
        TimeGrain.DAY: "CAST({col} AS DATE)",
        TimeGrain.WEEK: "DATEADD(DAY, 1 - DATEPART(WEEKDAY, {col}), CAST({col} AS DATE))",
        TimeGrain.MONTH: "DATEADD(DAY, 1 - DATEPART(DAY, {col}), CAST({col} AS DATE))",
        TimeGrain.YEAR: "DATEADD(DAY, 1 - DATEPART(DAYOFYEAR, {col}), CAST({col} AS DATE))",
    }

    @classmethod
    def convert_dttm(cls, target_type: str, dttm: datetime, db_extra: Optional[dict[str, Any]] = None) -> Optional[str]:
        sqla_type = cls.get_sqla_column_type(target_type)
        if isinstance(sqla_type, types.Date):
            return "TO_DATE('%s', 'YYYY-MM-DD')" % dttm.date().isoformat()
        if isinstance(sqla_type, types.DateTime):
            return "TO_TIMESTAMP('%s', 'YYYY-MM-DD HH24:MI:SS')" % dttm.isoformat(sep=" ", timespec="seconds")
        return None
