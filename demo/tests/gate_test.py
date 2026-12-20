"""Gate checks with positive controls. Needs the gate on 127.0.0.1:8952 and WM_GATE_KEY in env."""
import os, socket, sys, http.client
K = os.environ["WM_GATE_KEY"]; H, P = "127.0.0.1", int(os.environ.get("GATE_PORT", "8952"))
fails = []
def req(method, path, headers=None, body=None):
    c = http.client.HTTPConnection(H, P, timeout=30)
    h = {"X-WM-Gate": K, "X-WM-Client": "203.0.113.9"}; h.update(headers or {})
    c.request(method, path, body=body, headers=h); r = c.getresponse(); d = r.read(); c.close(); return r.status, d
def expect(name, got, want):
    ok = got in want if isinstance(want, tuple) else got == want
    print(("PASS " if ok else "FAIL ") + name, got)
    if not ok: fails.append(name)
expect("index 200", req("GET", "/crunchco/index.html")[0], 200)
# server-rendered snapshot: a visitor without JavaScript sees the numbers, not a sign-in form or "Loading"
import re as _re, html as _html
for path in ("/", "/crunchco/", "/crunchco/index.html"):
    st, page = req("GET", path)
    text = _html.unescape(_re.sub(r"(?s)<[^>]+>", " ", _re.sub(r"(?is)<(script|style|svg)\b.*?</\1>", " ", page.decode())))
    expect(f"page {path} 200", st, 200)
    expect(f"page {path}: no sign-in form", "Sign in to Warehouse Monday" in text or 'id="pass" type="password"' in page.decode(), False)
    expect(f"page {path}: no Loading placeholder", bool(_re.search(r"\bLoading\b", text)), False)
    expect(f"page {path}: KPI tiles rendered", page.decode().count('class="kpi '), 6)
    expect(f"page {path}: Do this first rendered", page.decode().count('<li class="action sev') >= 1, True)
    expect(f"page {path}: shortage outlook rendered", "open store orders" in text and "past their ETA" in text, True)
    expect(f"page {path}: main visible", '<main id="app">' in page.decode(), True)
# positive control: the plain app page (straight from the container, not through the gate) must fail the same checks
import urllib.request as _u
raw = _u.urlopen("http://" + os.environ.get("WM_UPSTREAM", "127.0.0.1:8951") + "/crunchco/index.html", timeout=20).read().decode()
expect("control: plain app page has the sign-in form", "Sign in to Warehouse Monday" in raw, True)
expect("control: plain app page has no KPI tiles", raw.count('class="kpi '), 0)
expect("monday 200", req("GET", "/crunchco/api/monday")[0], 200)
expect("lots ?item ok", req("GET", "/crunchco/api/lots/next?item=PART003")[0], 200)
expect("IRISUsername query refused", req("GET", "/crunchco/api/monday?IRISUsername=_SYSTEM&IRISPassword=SYS")[0], 404)
expect("CSPCHD query refused", req("GET", "/crunchco/api/monday?CSPCHD=abc")[0], 404)
expect("unknown param refused", req("GET", "/crunchco/api/lots/next?item=PART003&x=1")[0], 404)
expect("TE refused", req("POST", "/crunchco/api/actions/draft-po", {"Transfer-Encoding": "chunked", "Content-Type": "application/json"}, b"0\r\n\r\n")[0], (400, 501))
expect("GET with body refused", req("GET", "/crunchco/api/monday", {"Content-Length": "5"}, b"hello")[0], 400)
# desync control: a refused POST whose body is a partial request, then a normal request on the SAME socket
s = socket.create_connection((H, P), timeout=10)
evil = b"GET /crunchco/api/health HTTP/1.1\r\nX-Junk: "
s.sendall(b"POST /crunchco/index.html HTTP/1.1\r\nHost: x\r\nX-WM-Gate: " + K.encode() + b"\r\nContent-Type: application/json\r\nContent-Length: " +
          str(len(evil)).encode() + b"\r\n\r\n" + evil)
import time
buf = b""; t0 = time.time()
try:
    s.sendall(b"GET /crunchco/api/monday HTTP/1.1\r\nHost: x\r\nX-WM-Gate: " + K.encode() + b"\r\n\r\n")
except OSError:
    pass
s.settimeout(3)
while time.time() - t0 < 6:
    try:
        d = s.recv(65536)
    except (socket.timeout, OSError):
        break
    if not d:
        break
    buf += d
first = buf.split(b"\r\n")[0]
closed = buf.count(b"HTTP/1.1 ") == 1
s.close()
expect("refused POST -> 404", first.split(b"\r\n")[0], b"HTTP/1.1 404 Not Found")
expect("desync: connection closed after refusal", closed, True)
expect("no key -> 404", http.client.HTTPConnection(H, P) and (lambda c: (c.request("GET", "/crunchco/index.html"), c.getresponse().status)[1])(http.client.HTTPConnection(H, P)), 404)
print("FAILS:", fails); sys.exit(1 if fails else 0)
