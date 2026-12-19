# CrunchCo "Warehouse Monday" on InterSystems Supply Chain Orchestrator (Community Edition).
# Everything (dataset, cubes, KPIs, issues, production items, dashboard) is installed at build time,
# so `docker compose up` gives a ready app.
ARG IMAGE=containers.intersystems.com/intersystems/supplychainorchestrator-community:2026.1-1.7.3
FROM ${IMAGE}

ENV APP_DIR=/home/irisowner/crunchco
WORKDIR /opt/irisbuild
COPY --chown=irisowner:irisowner src ${APP_DIR}/src
COPY --chown=irisowner:irisowner kpi ${APP_DIR}/kpi
COPY --chown=irisowner:irisowner data ${APP_DIR}/data
COPY --chown=irisowner:irisowner web ${APP_DIR}/web
COPY --chown=irisowner:irisowner iris.script /opt/irisbuild/iris.script

# password of the read-only SQL login "bireader" for external BI tools (CrunchCo.Setup.Installer.BIReader)
ARG BI_PASSWORD=bireader
RUN iris start IRIS \
 && iris session IRIS < /opt/irisbuild/iris.script \
 && iris stop IRIS quietly
