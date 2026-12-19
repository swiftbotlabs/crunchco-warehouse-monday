#!/usr/bin/env bash
# Wall-clock install time of this checkout: from the first command to a healthy dashboard.
#
#   scripts/measure_install.sh [--empty-store DIR]
#
#   --empty-store DIR  podman only: use a new, empty image store in DIR (must not exist yet), so nothing is cached:
#                      the SCO image is pulled again and every layer is built. Delete DIR afterwards with
#                      `podman unshare rm -rf DIR` (the files belong to your podman user namespace).
#   env: WEB_PORT / SUPERSERVER_PORT (as in docker-compose.yml), COMPOSE (default: podman-compose if installed,
#        else "docker compose"), CRUNCHCO_USER / CRUNCHCO_PASS (default superuser / SYS)
#
# It times three steps: pulling the SCO base image, `compose up -d --build` (build = load the dataset, compile,
# build the cubes, KPIs, issues and dashboards), and waiting for /crunchco/api/health to answer 200. It prints a
# record with the machine, the image cache state and whether the dataset had to be downloaded.
# Exit code 0 only when the dashboard is healthy.
set -uo pipefail
cd "$(dirname "$0")/.."
STORE=""
[ "${1:-}" = "--empty-store" ] && STORE="${2:?--empty-store needs a directory}"
WEB_PORT="${WEB_PORT:-52773}"
AUTH="${CRUNCHCO_USER:-superuser}:${CRUNCHCO_PASS:-SYS}"
if [ -n "${COMPOSE:-}" ]; then :; elif command -v podman-compose >/dev/null; then COMPOSE=podman-compose; else COMPOSE="docker compose"; fi
ENGINE=podman; [[ "$COMPOSE" == docker* ]] && ENGINE=docker

if [ -n "$STORE" ]; then
  [ "$ENGINE" = podman ] || { echo "--empty-store works with podman only" >&2; exit 2; }
  [ ! -e "$STORE" ] || [ -z "$(ls -A "$STORE")" ] || { echo "$STORE is not empty" >&2; exit 2; }
  mkdir -p "$STORE/root"
  run="${XDG_RUNTIME_DIR:-/run/user/$(id -u)}/crunchco-measure-$$"     # pasta may only write under /run/user
  printf '[storage]\ndriver = "overlay"\ngraphroot = "%s"\nrunroot = "%s"\n' "$(cd "$STORE" && pwd)/root" "$run" > "$STORE/storage.conf"
  export CONTAINERS_STORAGE_CONF="$(cd "$STORE" && pwd)/storage.conf"
  if [ -z "${CONTAINERS_CONF:-}" ] && ! systemctl --user is-system-running >/dev/null 2>&1; then
    # no systemd user session (e.g. an ssh-only VM): podman falls back to cgroupfs, but image builds don't
    printf '[engine]\ncgroup_manager = "cgroupfs"\n' > "$STORE/containers.conf"
    export CONTAINERS_CONF="$(cd "$STORE" && pwd)/containers.conf"
  fi
fi

IMAGE=$(sed -n 's/^ARG IMAGE=//p' Dockerfile | head -1)
if [ -n "$STORE" ]; then cache="empty (new image store)"
elif $ENGINE image inspect "$IMAGE" >/dev/null 2>&1; then cache="SCO image already pulled (app layers may be cached too)"
else cache="SCO image not pulled yet"; fi
if (cd data/dataset && sha256sum --quiet -c SHA256SUMS >/dev/null 2>&1); then
  dataset="already in data/dataset ($(wc -l < data/dataset/SHA256SUMS) files, SHA-256 checked, download skipped)"
else
  dataset="downloaded by the build (pinned commit, SHA-256 checked)"
fi
cpu=$(sed -n 's/^model name[[:space:]]*: //p' /proc/cpuinfo 2>/dev/null | head -1)
ram=$(awk '/^MemTotal/ {printf "%d", $2 / 1048576 + 0.5}' /proc/meminfo 2>/dev/null)
ver=$($ENGINE --version 2>/dev/null | head -1)
cver=$($COMPOSE --version 2>/dev/null | grep -i compose | head -1)
echo "date: $(date -u +%Y-%m-%d)"
echo "commit: $(git rev-parse --short HEAD 2>/dev/null || echo unknown)"
echo "machine: $(uname -m), $(nproc) vCPU (${cpu:-unknown CPU}), ${ram:-?} GB RAM; ${ver}; ${cver}"
echo "image cache: $cache"
echo "dataset: $dataset"

t0=$(date +%s); echo "START $(date -u +%FT%TZ)"
$ENGINE pull -q "$IMAGE" >/dev/null 2>&1 || { echo "PULL FAILED: $IMAGE"; exit 1; }
t1=$(date +%s); echo "PULL $((t1 - t0)) s"
log=$(mktemp "${TMPDIR:-/tmp}/measure-install.XXXXXX")
$COMPOSE up -d --build > "$log" 2>&1; rc=$?
t2=$(date +%s); echo "BUILD+START rc=$rc $((t2 - t1)) s (log: $log)"
[ $rc -eq 0 ] || { tail -20 "$log"; exit 1; }
code=000
for _ in $(seq 1 150); do
  code=$(curl -s -o /dev/null -w '%{http_code}' -u "$AUTH" "http://127.0.0.1:$WEB_PORT/crunchco/api/health")
  [ "$code" = "200" ] && break
  sleep 2
done
t3=$(date +%s); echo "HEALTH $code $((t3 - t2)) s"
echo "TOTAL $((t3 - t0)) s ($((($t3 - t0) / 60)) min $((($t3 - t0) % 60)) s)"
[ "$code" = "200" ]
