"""Apache Superset settings for the optional Warehouse Monday BI report (local demo, bound to 127.0.0.1)."""
import os
import pathlib

_home = pathlib.Path(os.environ.get("SUPERSET_HOME", "/app/superset_home"))
# The secret key signs sessions. bi/start.sh writes a random one into the Superset volume on first start
# (or set SUPERSET_SECRET_KEY); there is no shared default.
SECRET_KEY = os.environ.get("SUPERSET_SECRET_KEY") or (_home / "secret_key").read_text().strip()
SQLALCHEMY_DATABASE_URI = "sqlite:///" + str(_home / "superset.db")   # Superset's own metadata, not SCO data

# iris:// URIs use the InterSystems driver through bi/iris_sa14.py (SQLAlchemy 1.4 hook for sqlalchemy-iris)
from sqlalchemy.dialects import registry as _registry  # noqa: E402

_registry.register("iris", "iris_sa14", "IRISDialect")

FEATURE_FLAGS = {"DASHBOARD_CROSS_FILTERS": True}
ROW_LIMIT = 5000
SUPERSET_WEBSERVER_TIMEOUT = 120

# Query results are cached for 60 s, so the report is never more than a minute behind SCO.
_cache = {"CACHE_TYPE": "SimpleCache", "CACHE_DEFAULT_TIMEOUT": 60}
CACHE_CONFIG = DATA_CACHE_CONFIG = FILTER_STATE_CACHE_CONFIG = EXPLORE_FORM_DATA_CACHE_CONFIG = _cache
