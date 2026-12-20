#!/usr/bin/env python3
"""Run a cloudflared quick tunnel to the demo gate and keep the Worker's TUNNEL_URL secret pointing at it.

A quick tunnel gets a new random *.trycloudflare.com host on every start, so each time cloudflared prints its
URL this script stores it in the Worker (wrangler secret put TUNNEL_URL) and then checks the public URL end to end.
If cloudflared exits, this exits non-zero and systemd restarts both. One log line per event.
"""
import os
import re
import subprocess
import sys
import threading
import time
import urllib.request

GATE = os.environ.get("WM_LISTEN", "127.0.0.1:8952")
WORKER_DIR = os.path.join(os.path.dirname(os.path.abspath(__file__)), "worker")
PUBLIC = os.environ.get("WM_PUBLIC_URL", "https://warehouse-monday.swiftbotlab.workers.dev")
URL_RE = re.compile(r"https://[a-z0-9-]+\.trycloudflare\.com")


def log(*a):
    print(time.strftime("%Y-%m-%dT%H:%M:%SZ"), *a, flush=True)


def put_secret(url):
    env = {k: os.environ[k] for k in ("PATH", "HOME", "CLOUDFLARE_API_TOKEN") if k in os.environ}
    p = subprocess.run([os.path.join(WORKER_DIR, "node_modules", ".bin", "wrangler"), "secret", "put", "TUNNEL_URL"],
                       cwd=WORKER_DIR, input=url + "\n",
                       capture_output=True, text=True, env=env, timeout=180)
    ok = p.returncode == 0
    log("secret-put", "ok" if ok else f"FAIL rc={p.returncode}", (p.stderr or p.stdout)[-200:].replace("\n", " ") if not ok else "")
    return ok


def check_public():
    last = ""
    for i in range(12):
        time.sleep(10)
        try:
            with urllib.request.urlopen(PUBLIC + "/crunchco/api/health", timeout=20) as r:
                if r.status == 200:
                    log("public-check ok", PUBLIC)
                    return
        except Exception as e:
            last = type(e).__name__ + " " + str(e)[:80]
    log("public-check FAIL", PUBLIC, last)


def main():
    cf_env = {"PATH": "/usr/local/bin:/usr/bin:/bin", "HOME": os.environ.get("HOME", "/tmp")}
    p = subprocess.Popen(["/usr/local/bin/cloudflared", "tunnel", "--no-autoupdate", "--url", "http://" + GATE],
                         stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, env=cf_env)
    seen = None
    for line in p.stdout:
        m = URL_RE.search(line)
        if m and m.group(0) != seen:
            seen = m.group(0)
            log("tunnel", seen)
            if put_secret(seen):
                threading.Thread(target=check_public, daemon=True).start()
        elif "ERR" in line:
            log("cloudflared", line.strip()[-200:])
    rc = p.wait()
    log("cloudflared exited", rc)
    sys.exit(1)


if __name__ == "__main__":
    main()
