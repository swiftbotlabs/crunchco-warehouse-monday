#!/usr/bin/env python3
"""Warehouse Monday online demo gate.

Sits between the public Worker (via a cloudflared tunnel) and the demo IRIS container.
Only the dashboard's static files and the app's own REST routes pass. Everything else
(management portal, SCO's own APIs, /csp/*, any other path) answers 404. A request must
carry the shared gate key that only the Worker holds, so the tunnel URL alone opens nothing.
The visitor never signs in: the gate drops any Authorization the browser sends and adds
the limited demo user's credentials. Stdlib only.

Env (from secrets/wm_demo.env, loaded by systemd EnvironmentFile):
  WM_GATE_KEY      shared key; the Worker sends it as X-WM-Gate
  WM_DEMO_PW       password of the IRIS user "demo" (limited roles, see setup_demo_user.os)
  WM_UPSTREAM      default 127.0.0.1:8951 (the demo container's web port)
  WM_LISTEN        default 127.0.0.1:8952
"""
import base64
import hmac
import json
import ipaddress
import http.client
import http.server
import os
import re
import sys
import threading
import time
from collections import defaultdict, deque

UPSTREAM = os.environ.get("WM_UPSTREAM", "127.0.0.1:8951")
LISTEN = os.environ.get("WM_LISTEN", "127.0.0.1:8952")
GATE_KEY = os.environ.get("WM_GATE_KEY", "")
DEMO_USER = "demo"
DEMO_PW = os.environ.get("WM_DEMO_PW", "")
HERE = os.path.dirname(os.path.abspath(__file__))
BOOT_JS = open(os.path.join(HERE, "boot.js"), "rb").read()
sys.path.append(HERE)  # -I leaves the script's own folder off sys.path; snapshot.py sits next to this file
import snapshot  # noqa: E402

PAGE_PATHS = ("/", "/crunchco", "/crunchco/", "/crunchco/index.html")
PAGE_TTL = 60  # seconds a server-rendered page is reused; any write-back clears it
_page_lock = threading.Lock()
_page_done = threading.Condition(_page_lock)
# html: last page built (kept as the fallback when a rebuild fails); gen: bumped by every write-back;
# built_gen: the gen the page was built at; building: one rebuild at a time, others get the last page meanwhile
_page_cache = {"at": -1e9, "html": None, "gen": 0, "built_gen": -1, "building": False, "fail_at": -1e9}
PAGE_FAIL_TTL = 10  # after a failed rebuild, serve the last page for this long before trying again
UPSTREAM_TIMEOUT = 8

SEG = r"[A-Za-z0-9_-]{1,40}"
STATIC = re.compile(r"^/crunchco/(index\.html|app\.js|app\.css)?$")
API_GET = re.compile(r"^/crunchco/api/(health|monday|outlook|lots/next|lots/next/" + SEG + r"|lots/" + SEG + r"|actions/log)$")
API_POST = re.compile(r"^/crunchco/api/(humidity/refresh|actions/close-issue|actions/draft-po)$")
QUERY_PARAM = re.compile(r"^(item|asOf|minDays|mode|n)=[A-Za-z0-9._:-]{0,64}$")
MAX_BODY = 4096

# per client (IPv6 by /64): 120 requests and 15 writes a minute;
# all clients: 900 requests a minute, 300 writes an hour, 6 weather refreshes an hour (never reset by a flood)
LIMITS = {"req": (120, 60), "write": (15, 60)}
GLOBAL = {"req": (900, 60), "write": (300, 3600), "weather": (6, 3600)}
SECURITY_HEADERS = {
    "X-Content-Type-Options": "nosniff",
    "X-Frame-Options": "DENY",
    "Referrer-Policy": "no-referrer",
    "Content-Security-Policy": "default-src 'self'; script-src 'self'; style-src 'self' 'unsafe-inline'; "
                               "img-src 'self' data:; connect-src 'self'; frame-ancestors 'none'; base-uri 'none'; form-action 'self'",
    "Cache-Control": "no-store",
}
PASS_RESPONSE = {"content-type", "etag", "last-modified"}

_lock = threading.Lock()
_hits = defaultdict(deque)      # per client
_global = defaultdict(deque)    # never cleared
_slots = threading.BoundedSemaphore(8)


def _allow(store, bucket, limit, window, now):
    q = store[bucket]
    while q and q[0] <= now - window:
        q.popleft()
    if len(q) >= limit:
        return False
    q.append(now)
    return True


def client_key(ip):
    try:
        a = ipaddress.ip_address(ip.strip())
        if a.version == 6:
            return str(ipaddress.ip_network(f"{a}/64", strict=False))
        return str(a)
    except ValueError:
        return "unknown"


def rate_ok(client, write, weather):
    now = time.monotonic()
    with _lock:
        if len(_hits) > 20000:  # drop only clients whose windows have expired
            for k in [k for k, q in _hits.items() if not q or q[-1] <= now - 60]:
                del _hits[k]
        if not _allow(_global, "req", *GLOBAL["req"], now):
            return False
        if not _allow(_hits, "req:" + client, *LIMITS["req"], now):
            return False
        if write and not _allow(_hits, "write:" + client, *LIMITS["write"], now):
            return False
        if write and not _allow(_global, "write", *GLOBAL["write"], now):
            return False
        if weather and not _allow(_global, "weather", *GLOBAL["weather"], now):
            return False
    return True


def log(*parts):
    sys.stdout.write(time.strftime("%Y-%m-%dT%H:%M:%SZ ", time.gmtime()) + " ".join(str(p) for p in parts) + "\n")
    sys.stdout.flush()


class Gate(http.server.BaseHTTPRequestHandler):
    server_version = "wm-demo"
    sys_version = ""
    protocol_version = "HTTP/1.1"
    timeout = 30

    def log_message(self, fmt, *args):
        pass

    def _send(self, code, body=b"", ctype="text/plain; charset=utf-8", extra=None):
        if code >= 400:  # never keep a connection whose request we refused (its body may be unread)
            self.close_connection = True
        self.send_response(code)
        if code >= 400:
            self.send_header("Connection", "close")
        for k, v in SECURITY_HEADERS.items():
            self.send_header(k, v)
        if body or code != 304:
            self.send_header("Content-Type", ctype)
        for k, v in (extra or {}).items():
            self.send_header(k, v)
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        if self.command != "HEAD":
            self.wfile.write(body)

    def _deny(self, code=404, msg="Not found"):
        self._send(code, (msg + "\n").encode())

    def do_GET(self):
        self._handle("GET")

    def do_HEAD(self):
        self._handle("HEAD")

    def do_POST(self):
        self._handle("POST")

    def do_PUT(self):
        self._deny(405, "Method not allowed")

    do_DELETE = do_PATCH = do_OPTIONS = do_PUT

    def _handle(self, method):
        client = "?"
        try:
            key = self.headers.get("X-WM-Gate", "")
            if not GATE_KEY or not hmac.compare_digest(key.encode(), GATE_KEY.encode()):
                log("deny-key", method, self.path[:80])
                return self._deny()
            client = client_key((self.headers.get("X-WM-Client") or "")[:64])
            cls = self.headers.get_all("Content-Length") or []
            if self.headers.get("Transfer-Encoding") is not None or len(cls) > 1 or (method != "POST" and cls and cls[0].strip() != "0"):
                log("deny-framing", client, method)
                return self._deny(400, "Bad request")
            raw = self.path
            if "?" in raw:
                path, query = raw.split("?", 1)
            else:
                path, query = raw, ""
            if "%" in path or "//" in path or ".." in path or "\\" in path or len(query) > 200 or \
                    (query and not all(QUERY_PARAM.match(x) for x in query.split("&"))):
                log("deny-path", client, method, raw[:80])
                return self._deny()
            if path in PAGE_PATHS and method in ("GET", "HEAD"):
                if not rate_ok(client, False, False):
                    log("rate", client, method, path)
                    return self._deny(429, "The shared demo is busy. Try again in a minute.")
                return self._page(method, client)
            if path == "/crunchco/demo-boot.js" and method in ("GET", "HEAD"):
                return self._send(200, BOOT_JS, "text/javascript; charset=utf-8")
            write = method == "POST"
            if method in ("GET", "HEAD"):
                ok = STATIC.match(path) or API_GET.match(path)
            else:
                ok = API_POST.match(path)
            if not ok:
                log("deny-route", client, method, path[:80])
                return self._deny()
            body = b""
            if write:
                ctype = self.headers.get("Content-Type", "")
                try:
                    n = int(self.headers.get("Content-Length", "0"))
                except ValueError:
                    return self._deny(400, "Bad request")
                if n < 0 or n > MAX_BODY:
                    return self._deny(413, "Body too large")
                if n and not ctype.lower().startswith("application/json"):
                    return self._deny(415, "JSON only")
                body = self.rfile.read(n) if n else b""
            if not rate_ok(client, write, path.endswith("/humidity/refresh")):
                log("rate", client, method, path)
                return self._send(429, b'{"error":{"code":"DEMO_RATE_LIMIT","message":"The shared demo is busy. Try again in a minute."}}',
                                  "application/json", {"Retry-After": "60"})
            if not _slots.acquire(timeout=10):
                return self._deny(503, "Busy")
            try:
                self._forward(method, path if path != "/crunchco/" else "/crunchco/index.html", query, body, client)
            finally:
                _slots.release()
        except (BrokenPipeError, ConnectionResetError):
            pass
        except Exception as e:  # never leak internals
            log("error", client, type(e).__name__)
            try:
                self._deny(502, "Demo backend unavailable")
            except Exception:
                pass

    def _page(self, method, client):
        page, how = cached_page()  # no API slot held: at most one rebuild runs, everyone else gets a built page
        if page is None:
            return self._deny(502, "Demo backend unavailable")
        log("page", client, method, how, len(page))
        self._send(200, page if method != "HEAD" else b"", "text/html; charset=utf-8")

    def _forward(self, method, path, query, body, client):
        host, port = UPSTREAM.rsplit(":", 1)
        conn = http.client.HTTPConnection(host, int(port), timeout=30)
        headers = {"Accept": self.headers.get("Accept", "*/*")[:200], "Host": "localhost"}
        if path.startswith("/crunchco/api/"):
            tok = base64.b64encode(f"{DEMO_USER}:{DEMO_PW}".encode()).decode()
            headers["Authorization"] = "Basic " + tok
        if method == "POST":
            headers["Content-Type"] = "application/json"
            headers["Content-Length"] = str(len(body))
        conn.request(method, path + (("?" + query) if query else ""), body=body if method == "POST" else None, headers=headers)
        r = conn.getresponse()
        data = r.read(8 * 1024 * 1024 + 1)
        conn.close()
        if len(data) > 8 * 1024 * 1024:
            return self._deny(502, "Response too large")
        if path == "/crunchco/index.html" and r.status == 200:
            data = data.replace(b'<script src="app.js"', b'<script src="demo-boot.js"></script>\n<script src="app.js"', 1)
        extra = {}
        for k, v in r.getheaders():
            if k.lower() in PASS_RESPONSE:
                extra[k] = v
        ctype = extra.pop("Content-Type", None) or extra.pop("content-type", None) or "application/octet-stream"
        status = r.status
        if status == 401:  # never show a browser sign-in box; the demo login is broken if this happens
            status, data, ctype = 502, b'{"error":{"code":"DEMO_LOGIN","message":"Demo sign-in failed on the server."}}', "application/json"
        if method == "POST" and status in (200, 201):
            with _page_lock:  # held only for this bump, never during a rebuild
                _page_cache["gen"] += 1
        log("ok", client, method, path, status, len(data))
        self._send(status, data if method != "HEAD" else b"", ctype, extra)


def upstream_get(path, auth):
    host, port = UPSTREAM.rsplit(":", 1)
    conn = http.client.HTTPConnection(host, int(port), timeout=UPSTREAM_TIMEOUT)
    headers = {"Accept": "application/json" if auth else "text/html", "Host": "localhost"}
    if auth:
        headers["Authorization"] = "Basic " + base64.b64encode(f"{DEMO_USER}:{DEMO_PW}".encode()).decode()
    try:
        conn.request("GET", path, headers=headers)
        r = conn.getresponse()
        return r.status, r.read(8 * 1024 * 1024)
    finally:
        conn.close()


def build_page():
    """index.html with the dashboard's numbers already in it (demo/snapshot.py), or the plain page if the API fails."""
    st, tpl = upstream_get("/crunchco/index.html", False)
    if st != 200:
        raise RuntimeError(f"index {st}")
    tpl = tpl.decode("utf-8")
    st, mon = upstream_get("/crunchco/api/monday", True)
    if st != 200:
        raise RuntimeError(f"monday {st}")
    monday = json.loads(mon)
    outlook = lot = None
    try:
        st, out = upstream_get("/crunchco/api/outlook", True)
        outlook = json.loads(out) if st == 200 else None
        st, lb = upstream_get("/crunchco/api/lots/next/PART003", True)
        lot = (st, json.loads(lb))
    except (OSError, ValueError, http.client.HTTPException) as e:
        log("snapshot-partial", type(e).__name__)
    page, misses = snapshot.render_page(tpl, monday, outlook, lot)
    if misses:
        log("snapshot-misses", ",".join(misses))
    return page.encode("utf-8")


def plain_page():
    st, tpl = upstream_get("/crunchco/index.html", False)
    if st != 200:
        return None
    return tpl.replace(b'<script src="app.js"', b'<script src="/crunchco/demo-boot.js"></script>\n<script src="/crunchco/app.js"', 1) \
              .replace(b'href="app.css"', b'href="/crunchco/app.css"', 1)


def cached_page():
    """The rendered page, rebuilt at most once a minute (or after a write-back), by one request at a time.
    While a rebuild runs, or for a few seconds after one failed, other visitors get the last page built."""
    c = _page_cache
    with _page_lock:
        now = time.monotonic()
        fresh = c["html"] is not None and now - c["at"] < PAGE_TTL and c["built_gen"] == c["gen"]
        if fresh:
            return c["html"], "cache"
        if c["html"] is not None and (c["building"] or now - c["fail_at"] < PAGE_FAIL_TTL):
            return c["html"], "stale"
        if c["building"]:  # first page ever is being built: wait for it, briefly
            _page_done.wait(timeout=5 * UPSTREAM_TIMEOUT)
            if c["html"] is not None:
                return c["html"], "waited"
            return plain_page_safe(), "plain"
        c["building"] = True
        gen = c["gen"]
    page = err = None
    try:
        page = build_page()
    except Exception as e:  # API down: keep serving the last good page (or the plain one); the browser retries via JS
        err = e
        log("snapshot-fail", type(e).__name__, str(e)[:60])
    with _page_lock:
        c["building"] = False
        if page is not None:
            c.update(html=page, at=time.monotonic(), built_gen=gen)
        else:
            c["fail_at"] = time.monotonic()
        _page_done.notify_all()
        if page is not None:
            return page, "fresh"
        if c["html"] is not None:
            return c["html"], "last-good"
    return plain_page_safe(), "plain"


def plain_page_safe():
    try:
        return plain_page()
    except (OSError, http.client.HTTPException):
        return None


class Server(http.server.ThreadingHTTPServer):
    daemon_threads = True
    request_queue_size = 32


def main():
    if not GATE_KEY or len(GATE_KEY) < 24 or not DEMO_PW:
        print("WM_GATE_KEY (>=24 chars) and WM_DEMO_PW are required", file=sys.stderr)
        sys.exit(2)
    host, port = LISTEN.rsplit(":", 1)
    if host not in ("127.0.0.1", "::1", "localhost"):
        print("gate listens on loopback only", file=sys.stderr)
        sys.exit(2)
    if port == "8787":
        print("port 8787 is reserved", file=sys.stderr)
        sys.exit(2)
    log("listening", LISTEN, "->", UPSTREAM)
    Server((host, int(port)), Gate).serve_forever()


if __name__ == "__main__":
    main()
