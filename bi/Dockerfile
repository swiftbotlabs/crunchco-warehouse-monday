# Optional BI service for Warehouse Monday: Apache Superset (official image, pinned by digest) with the
# InterSystems IRIS SQLAlchemy dialect. Started with `docker compose --profile bi up -d --build`.
FROM docker.io/apache/superset:6.1.0@sha256:16b50bbef6648912a79e3293d418fefa743ce555d36c5af6b85d859119ed7f88

USER root
COPY requirements.txt /app/bi/requirements.txt
RUN uv pip install --no-cache --python /app/.venv/bin/python --no-deps --require-hashes -r /app/bi/requirements.txt
COPY superset_config.py iris_sa14.py /app/pythonpath/
COPY iris_engine_spec.py /app/superset/db_engine_specs/iris.py
COPY start.sh import_report.py check_order.py /app/bi/
COPY report /app/bi/report
RUN chmod 0755 /app/bi/start.sh && chmod -R a+rX /app/bi /app/pythonpath
USER superset
ENV SUPERSET_PORT=8088
HEALTHCHECK --interval=15s --timeout=5s --start-period=120s --retries=8 CMD curl -fsS http://localhost:8088/health || exit 1
CMD ["/app/bi/start.sh"]
