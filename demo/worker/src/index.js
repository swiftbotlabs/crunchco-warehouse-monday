// Warehouse Monday online demo: a stable public URL in front of the demo gate on our server.
// The gate (reached through a cloudflared tunnel) only answers requests that carry GATE_KEY,
// and it allows only the dashboard and the app's own REST routes.
const PASS = ["accept", "content-type", "if-none-match"];
const DOWN = `<!doctype html><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
<title>Warehouse Monday demo</title><body style="font:16px/1.5 system-ui,sans-serif;max-width:38rem;margin:4rem auto;padding:0 1rem">
<h1>The demo is restarting</h1><p>The live Warehouse Monday demo resets its data every 6 hours and is coming back up.
Please try again in a minute or two.</p></body>`;

export default {
  async fetch(request, env) {
    const url = new URL(request.url);
    if (!["GET", "HEAD", "POST"].includes(request.method)) {
      return new Response("Method not allowed\n", { status: 405 });
    }
    const len = Number(request.headers.get("content-length") || "0");
    if (request.method === "POST" && (len > 4096 || Number.isNaN(len))) {
      return new Response("Body too large\n", { status: 413 });
    }
    if (!env.TUNNEL_URL || !env.GATE_KEY) return down();
    const headers = new Headers();
    for (const h of PASS) {
      const v = request.headers.get(h);
      if (v) headers.set(h, v);
    }
    headers.set("X-WM-Gate", env.GATE_KEY);
    headers.set("X-WM-Client", request.headers.get("cf-connecting-ip") || "unknown");
    const target = env.TUNNEL_URL.replace(/\/+$/, "") + url.pathname + url.search;
    let body;
    if (request.method === "POST") {
      body = await request.arrayBuffer();
      if (body.byteLength > 4096) return new Response("Body too large\n", { status: 413 });
    }
    let resp;
    try {
      resp = await fetch(target, {
        method: request.method,
        headers,
        body,
        redirect: "manual",
      });
    } catch (e) {
      return down();
    }
    if ([502, 503, 504, 530].includes(resp.status) && (resp.headers.get("server") || "") !== "wm-demo") return down();
    const out = new Headers(resp.headers);
    out.delete("set-cookie");
    const loc = out.get("location");
    if (loc && loc.startsWith("/")) out.set("location", loc);
    return new Response(resp.body, { status: resp.status, headers: out });
  },
};

function down() {
  return new Response(DOWN, {
    status: 503,
    headers: { "content-type": "text/html; charset=utf-8", "retry-after": "60", "cache-control": "no-store" },
  });
}
