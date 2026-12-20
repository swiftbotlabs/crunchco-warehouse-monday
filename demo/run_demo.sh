#!/usr/bin/env bash
# Start the demo container from the clean image (fresh data every start), create the limited demo user,
# then wait in the foreground so systemd restarts it. A restart = a data reset.
# Secrets never go on a command line (sed/curl argv is readable in /proc): substituted in bash, curl reads -K from stdin.
set -euo pipefail
. /home/agent/agent/secrets/wm_demo.env
IMG="${WM_IMAGE:-localhost/wm-demo:7ba26cd}"
NAME=wm-demo
podman rm -f "$NAME" >/dev/null 2>&1 || true
# web port only, loopback only; no superserver port; memory, CPU and process caps for the shared VM
podman --cgroup-manager=cgroupfs run -d --rm --name "$NAME" --memory 1500m --memory-swap 1500m --cpus 1.5 --pids-limit 512 \
  -p 127.0.0.1:8951:52773 "$IMG" --check-caps false >/dev/null
code=000
for i in $(seq 1 90); do
  code=$(curl -s -o /dev/null -w '%{http_code}' http://127.0.0.1:8951/crunchco/index.html || true)
  [ "$code" = 200 ] && break; sleep 2
done
[ "$code" = 200 ] || { echo "demo web not up"; exit 1; }
case "$WM_DEMO_PW$WM_SU_PW" in *[!A-Za-z0-9]*) echo "demo passwords must be alphanumeric"; exit 1;; esac
script=$(</data/intersystems/demo/setup_demo_user.os)
script=${script//__PW__/$WM_DEMO_PW}
script=${script//__SUPW__/$WM_SU_PW}
out=$({ printf '%s\nhalt\n' "$script"; } | podman exec -i "$NAME" iris session IRIS -U SC 2>&1)
unset script
if ! grep -q "DEMOSETUP OK" <<<"$out" || grep -q "DEMOSETUP FAIL" <<<"$out"; then
  echo "demo user setup failed: $(grep -o 'DEMOSETUP FAIL [a-z]*' <<<"$out" | head -3 | tr '\n' ' ')"; exit 1
fi
unset out
c=$(printf 'user = "demo:%s"\n' "$WM_DEMO_PW" | curl -s -K - -o /dev/null -w '%{http_code}' http://127.0.0.1:8951/crunchco/api/monday)
[ "$c" = 200 ] || { echo "demo user cannot read /monday ($c)"; exit 1; }
echo "wm-demo up $(date -u +%FT%TZ) image $IMG"
exec podman wait "$NAME"
