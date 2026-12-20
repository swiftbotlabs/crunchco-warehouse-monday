"""Server-rendered snapshot of the dashboard, for the online demo only (stdlib only).

The dashboard (web/app.js) draws everything in the browser from /crunchco/api/monday and /crunchco/api/outlook.
A visitor without JavaScript (a link preview, a reader view, a reviewer's fetch tool) would see an empty page.
So the demo gate fills the same element ids with the same numbers on the server, as plain HTML, before it sends
index.html. With JavaScript on, app.js then redraws each element from the live API (charts become SVG, write-back
buttons work); without it, every number is already on the page.

Every value from the API is escaped here (html.escape), as app.js does with esc().
"""
import datetime
import html
import re

MONTHS = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]
WEEKDAYS = ["Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun"]


def esc(v):
    return html.escape("" if v is None else str(v), quote=True)


def num(v):
    try:
        return float(v or 0)
    except (TypeError, ValueError):
        return 0.0


def fmt(n, d=0):
    """Like Number(n).toLocaleString("en-US", {maximumFractionDigits: d})."""
    v = round(num(n), d)
    s = f"{v:,.{d}f}"
    if d and "." in s:
        s = s.rstrip("0").rstrip(".")
    return "0" if s in ("-0", "") else s


def money(n):
    return "$" + fmt(n)


def _date(iso):
    try:
        return datetime.date.fromisoformat(str(iso)[:10])
    except ValueError:
        return None


def day(iso):
    d = _date(iso) if iso else None
    return f"{MONTHS[d.month - 1]} {d.day}" if d else ""


def kpi(m, name):
    for k in m.get("kpis") or []:
        if k.get("name") == name:
            return k
    return {}


KPI_VIEW = [
    ("SupplierOnTimeDelivery", "Suppliers kept their promise", "%", "#suppliers",
     lambda k, m: f"{fmt(k['details']['rawValue'])} of {fmt(k['details']['baseValue'])} deliveries came by the date the supplier committed" if k.get("details") else ""),
    ("SupplierNeedDateMet", "Deliveries by our need date", "%", "#suppliers",
     lambda k, m: f"{fmt(k['details']['rawValue'])} of {fmt(k['details']['baseValue'])} came by the date our purchase order asked for" if k.get("details") else ""),
    ("ExpiringInventoryPct", "Stock too old to ship to stores", "%", "#stock",
     lambda k, m: f"{fmt(k['details']['rawValue'])} of {fmt(k['details']['baseValue'])} units expire before {day(m.get('shipCutoff'))} (stores need {m.get('minShelfLifeDays')} days)" if k.get("details") else ""),
    ("LateSalesOrders", "Late store orders", "", "#orders",
     lambda k, m: f"{fmt((m.get('lateOrders') or {}).get('overdueCount'))} not shipped, {fmt((m.get('lateOrders') or {}).get('inTransitLateCount'))} arriving late"),
    ("InboundShipmentsLate", "Inbound arriving late", "", "#suppliers", lambda k, m: "trucks on the road, past the date we asked for"),
    ("WarehouseDampRisk", "Dock humidity, next 48 h", "%", "#humidity",
     lambda k, m: f"highest est. RH at the {(m.get('humidity') or {}).get('dockTempC')}\u00b0C dock; alert at {(m.get('humidity') or {}).get('threshold')}%"),
]


def pct1(k, unit):
    d = k.get("details") or {}
    if unit == "%" and num(d.get("baseValue")):
        return round(1000 * num(d.get("rawValue")) / num(d.get("baseValue"))) / 10
    return k.get("value")


def render_kpis(m):
    out = []
    for name, label, unit, link, foot in KPI_VIEW:
        k = kpi(m, name)
        if "value" not in k:
            continue
        status = k.get("status") or "neutral"
        try:
            foot_text = foot(k, m)
        except (KeyError, TypeError, AttributeError):
            foot_text = ""
        word = {"red": "Act", "amber": "Watch", "green": "OK"}.get(status, "")
        val = "&ndash;" if k.get("value") is None else esc(fmt(pct1(k, unit), 1))
        out.append(f'<a class="kpi {esc(status)}" href="{link}" title="SCO Business KPI {esc(name)}">'
                   f'<div class="label">{esc(label)}</div>'
                   f'<div class="value">{val}{"<small>" + unit + "</small>" if unit else ""}</div>'
                   f'<div class="foot"><span>{esc(foot_text)}</span>{f"<span class={chr(34)}tag {esc(status)}{chr(34)}>{word}</span>" if word else ""}</div></a>')
    return "".join(out)


def when(c):
    if not c.get("deadline"):
        return ""
    if c.get("today"):
        return "Today"
    dl = str(c["deadline"])
    t = " " + dl[11:16] if len(dl) > 10 else ""
    d = _date(dl)
    wd = WEEKDAYS[d.weekday()] if d else ""
    return ("Overdue since " if c.get("overdue") else "") + f"{wd} {day(dl)}{t}"


def cost_html(c):
    if not c or c.get("error"):
        return ""
    parts = [f'<span class="cv"><b>{esc(fmt(c.get("units")))}</b> {esc(c.get("unitLabel"))}</span>',
             f'<span class="cv muted">{esc(c.get("usdLabel"))}</span>' if c.get("usd") is None
             else f'<span class="cv"><b>{esc(money(c.get("usd")))}</b> {esc(c.get("usdLabel"))}</span>']
    if c.get("deadline") or c.get("deadlineLabel"):
        cls = " overdue" if c.get("overdue") else (" today" if c.get("today") else "")
        parts.append(f'<span class="cv when{cls}">' + (f"<b>{esc(when(c))}:</b> " if c.get("deadline") else "") + f'{esc(c.get("deadlineLabel"))}</span>')
    math = c.get("math") or []
    return (f'<div class="cost"><span class="ck">If it waits</span>{"".join(parts)}</div>'
            '<details class="cost-math"><summary>How it adds up</summary>' + (f"<p>{esc(c.get('ifWait'))}</p>" if c.get("ifWait") else "") +
            "<ul>" + "".join(f"<li>{esc(t)}</li>" for t in math) + "</ul></details>")


def write_back_html(a):
    """The write-back buttons need JavaScript (they POST to SCO); without it they show, disabled, what they would do."""
    h = []
    act = a.get("act") or {}
    if act.get("kind") == "closeIssue":
        h.append(f'<button type="button" class="btn small" disabled title="Needs JavaScript">{esc(act.get("label"))}</button>')
    for d in a.get("drafts") or []:
        ex = d.get("existing")
        if ex:
            h.append(f'<div class="done">Draft PO <code>{esc(ex.get("uid"))}</code> is in SCO: {esc(fmt(ex.get("quantity")))} &times; {esc(d.get("name"))}'
                     f' from {esc(ex.get("supplier"))}, for {esc(day(ex.get("requestedDelivery")))}</div>')
        elif d.get("verdict") == "covered":
            h.append(f'<div class="covered">No PO needed for {esc(d.get("name"))}: {esc((d.get("recheck") or {}).get("summary"))}</div>')
        else:
            h.append(f'<button type="button" class="btn small ghost" disabled title="Needs JavaScript">Draft PO: {esc(fmt(d.get("quantity")))} &times; {esc(d.get("name"))}</button>'
                     + (f'<p class="hint recheck">{esc((d.get("recheck") or {}).get("summary"))}</p>' if d.get("recheck") else ""))
    return f'<div class="wb">{"".join(h)}</div>' if h else ""


def safe_link(v):
    """Only in-page anchors (the API sends #orders, #stock ...); anything else becomes "#"."""
    return v if isinstance(v, str) and re.fullmatch(r"#[A-Za-z][A-Za-z0-9-]{0,30}", v) else "#"


def render_actions(m):
    rows = []
    for a in m.get("actions") or []:
        items = a.get("items") or []
        rows.append(f'<li class="action sev{esc(a.get("severity"))}"><span class="n">{esc(a.get("rank"))}</span>'
                    f'<div class="body"><a href="{esc(safe_link(a.get("link")))}"><div class="area">{esc(a.get("area"))}</div>'
                    f'<div class="t">{esc(a.get("title"))}</div><div class="d">{esc(a.get("detail"))}</div>'
                    + ("<ul>" + "".join(f"<li>{esc(t)}</li>" for t in items) + "</ul>" if items else "") + "</a>"
                    + cost_html(a.get("cost")) + write_back_html(a) + "</div></li>")
    return "".join(rows) or '<li class="hint">Nothing urgent. Enjoy the coffee.</li>'


def render_late_trucks(lt):
    if not lt:
        return ""
    return ("<strong>Late trucks, two ways.</strong> "
            f"<strong>{fmt(lt.get('pastNeedDate'))}</strong> are in transit past the date we asked for (our PO date) \u2014 the \u201cInbound arriving late\u201d KPI above. "
            f"<strong>{fmt(lt.get('pastPromise'))}</strong> are past the date the supplier promised \u2014 the trucks the calls are about. "
            f"<strong>{fmt(lt.get('both'))}</strong> are both; they differ because the date we asked for and the date the supplier promised are rarely the same day "
            f"({fmt(lt.get('needOnly'))} late to us but still within the supplier\u2019s promise, {fmt(lt.get('promiseOnly'))} past the promise but within our date).")


def render_suppliers_table(rows):
    rows = sorted(rows or [], key=lambda r: num(r.get("keptPct1")))
    body = "".join(f"<tr><td>{esc(r.get('supplier'))}</td><td class=num>{esc(fmt(r.get('delivered')))}</td>"
                   f"<td class=num>{esc(fmt(r.get('keptPct1'), 1))}%</td><td class=num>{esc(fmt(r.get('needPct1'), 1))}%</td></tr>" for r in rows)
    return ('<div class="table-wrap"><table class="tbl" aria-label="Supplier on-time delivery by supplier"><thead><tr><th>Supplier</th>'
            '<th class=num>Deliveries</th><th class=num>Kept promise</th><th class=num>Met need</th>'
            f"</tr></thead><tbody>{body}</tbody></table></div>")


def render_weeks(weeks):
    if not weeks:
        return ""
    wk = lambda w: re.sub(r"^(\d{4})W", "wk ", str(w.get("week")))
    return ("<thead><tr><th>Delivery week</th>" + "".join(f"<th class=num>{esc(wk(w))}</th>" for w in weeks) + "</tr></thead><tbody>"
            "<tr><td>Kept its promise</td>" + "".join(f'<td class="num">{esc(w.get("keptPct"))}%</td>' for w in weeks) + "</tr>"
            "<tr><td>Met our need</td>" + "".join(f'<td class="num">{esc(w.get("needPct"))}%</td>' for w in weeks) + "</tr>"
            "<tr><td class=hint>Deliveries</td>" + "".join(f'<td class="num hint">{esc(fmt(w.get("delivered")))}</td>' for w in weeks) + "</tr></tbody>")


def render_humidity(h):
    hours = h.get("hours") or []
    hint = (("<strong>Demo replay</strong> of real Dec 2020 weather &middot; " if h.get("mode") == "demo" else "Live Open-Meteo &middot; ") +
            f"dew point &rarr; est. RH at a {esc(h.get('dockTempC'))}&deg;C dock &middot; SCO issue at {esc(h.get('threshold'))}% for 3 h+")
    if not hours:
        chart = '<p class="hint">No weather data yet.</p>'
    else:
        fc = [p for p in hours if p.get("forecast")]
        peak = max(fc or hours, key=lambda p: num(p.get("dockRH")))
        chart = (f'<p>Next 48 h: highest estimated dock humidity <strong>{esc(fmt(peak.get("dockRH")))}%</strong> on '
                 f'{esc(day(peak.get("t")))} at {esc(str(peak.get("t"))[11:16])} (alert at {esc(h.get("threshold"))}%, severe at {esc(h.get("severe"))}%). '
                 f'{len(hours)} hourly readings from the SCO production.</p>')
    issues = "".join(f'<li><span class="tag {"red" if num(i.get("severity")) >= 3 else "amber"}">SCO issue</span> {esc(i.get("description"))}</li>'
                     for i in h.get("openIssues") or []) or "<li>No open humidity issues.</li>"
    return hint, chart, issues


def render_stock(inv, m):
    t = inv.get("totals") or {}
    hint = (f"Can't ship = expires before {esc(day(m.get('shipCutoff')))} ({esc(m.get('minShelfLifeDays'))} days) &middot; "
            f"{esc(fmt(t.get('expired')))} expired, {esc(fmt(t.get('tooSoon')))} too close to ship ({esc(money(num(t.get('expiredValue')) + num(t.get('tooSoonValue'))))})")
    items = sorted(inv.get("items") or [], key=lambda r: (-num(r.get("belowMin")), -(num(r.get("expired")) + num(r.get("tooSoon")))))
    rows = "".join(
        f'<tr class="{"warn" if r.get("belowMin") else ""}"><td>{esc(r.get("name"))}' + (' <span class="tag red">below min</span>' if r.get("belowMin") else "") + "</td>"
        f"<td class=num>{esc(fmt(r.get('shippable')))}</td><td class=num>{esc(fmt(r.get('minStock')))}</td>"
        f"<td class=num>{esc(fmt(r.get('tooSoon')))}</td><td class=num>{esc(fmt(r.get('expired')))}</td><td></td>"
        f"<td class=num>{esc(money(r.get('valueAtRisk')))}</td><td>"
        + (f"{esc(fmt(r.get('inboundInTransit')))} &middot; ETA {esc(day(r.get('inboundNextEta')))}" if num(r.get("inboundInTransit")) else '<span class="hint">none</span>')
        + "</td></tr>" for r in items)
    table = ("<thead><tr><th>Item</th><th class=num>Shippable</th><th class=num>Min</th><th class=num>Too close</th><th class=num>Expired</th>"
             f"<th>Mix</th><th class=num>Value at risk</th><th>Inbound (in transit)</th></tr></thead><tbody>{rows}</tbody>")
    return hint, table


def render_orders(lo):
    summary = "".join(f'<span class="tag {"red" if str(r.get("label", "")).find("not shipped") > 0 else "amber"}">{esc(r.get("label"))}: {esc(fmt(r.get("value")))}</span>'
                      for r in lo.get("byStatus") or [])
    if lo.get("overdueValue"):
        summary += f' <span class="hint">{esc(money(lo.get("overdueValue")))} not shipped yet</span>'
    rows = "".join(f"<tr><td>{esc(o.get('store'))}</td><td>{esc(o.get('status'))}</td><td>{esc(day(o.get('committedShip')))}</td>"
                   f"<td class=num>{esc(o.get('daysOverdue'))}</td><td>{esc(day(o.get('committedDelivery')))}</td><td class=num>{esc(money(o.get('value')))}</td>"
                   f'<td><code title="{esc(o.get("order"))}">{esc(str(o.get("order") or "")[:8])}</code></td></tr>' for o in lo.get("overdue") or [])
    table = ("<thead><tr><th>Store</th><th>Status</th><th>Promised ship</th><th class=num>Days overdue</th><th>Promised delivery</th>"
             f"<th class=num>Value</th><th>Order</th></tr></thead><tbody>{rows}</tbody>")
    return summary, table


def render_revenue(rows):
    rows = sorted(rows or [], key=lambda r: -num(r.get("value")))
    body = "".join(f"<tr><td>{esc(str(r.get('label') or '').replace(' Basket', ''))}</td><td class=num>{esc(money(r.get('value')))}</td></tr>" for r in rows)
    return f'<div class="table-wrap"><table class="tbl" aria-label="Revenue by gift basket"><tbody>{body}</tbody></table></div>'


def render_integration(ig):
    msgs = ig.get("messages") or {"total": 0, "errors": 0}
    e, w = num(ig.get("errors")), num(ig.get("warnings"))
    head = ('<div class="ord-summary">'
            f'<span class="tag {"red" if e else "green"}">{fmt(e)} error{"" if e == 1 else "s"}</span>'
            f'<span class="tag {"amber" if w else "neutral"}">{fmt(w)} warning{"" if w == 1 else "s"}</span>'
            f'<span class="tag neutral">{fmt(msgs.get("total"))} messages, {fmt(msgs.get("errors"))} failed</span></div>')
    groups = ig.get("groups") or []
    if not groups:
        return head + '<p class="hint">Nothing logged. The weather feed and SCO\u2019s own production items are running clean.</p>'
    return head + '<ul class="issues">' + "".join(
        f'<li><span class="tag {"red" if g.get("severity") == "Error" else "amber"}">{esc(g.get("count"))}\u00d7 {esc(g.get("severity"))}</span> '
        f'<strong>{esc(g.get("item"))}</strong>: <span title="{esc(g.get("example"))}">{esc(g.get("signature"))}</span></li>' for g in groups) + "</ul>"


def render_fefo(lot):
    """lot = (status, body) of GET /lots/next/PART003, or None."""
    if not lot:
        return ""
    status, b = lot
    if status != 200:
        err = (b or {}).get("error") or {}
        return f'<div class="lotcard err"><div class="big">{esc(err.get("code"))}</div><div>{esc(err.get("message"))}</div></div>'
    l, sk = b.get("lot") or {}, b.get("skipped") or {}
    nxt = b.get("nextLots") or []
    return ('<div class="lotcard"><div class="muted">Pack from lot</div>'
            f'<div class="big"><code>{esc(l.get("lotId"))}</code></div>'
            f'<div>{esc(fmt(l.get("quantity")))} {esc(l.get("uom"))} &middot; expires <strong>{esc(day(l.get("expirationDate")))}</strong> ({esc(l.get("daysToExpiry"))} days left)</div>'
            f'<div class="muted">Skipped: {esc((sk.get("expired") or {}).get("lots"))} expired lot(s), {esc((sk.get("tooSoon") or {}).get("lots"))} lot(s) expiring before '
            f'{esc(day(b.get("shipCutoff")))} ({esc(fmt((sk.get("tooSoon") or {}).get("quantity")))} units).</div>'
            + (f'<div class="muted">Then: {", ".join(esc(day(n.get("expirationDate"))) + " (" + esc(fmt(n.get("quantity"))) + ")" for n in nxt)}</div>' if nxt else "")
            + "</div>")


def render_fefo_items(items, selected="PART003"):
    ids = [r.get("item") for r in items or []]
    sel = selected if selected in ids else (ids[0] if ids else "")
    return "".join(f'<option value="{esc(r.get("item"))}"{" selected" if r.get("item") == sel else ""}>{esc(str(r.get("item")) + " · " + str(r.get("name")))}</option>'
                   for r in items or [])


def render_outlook(d):
    s, skus, orders = d.get("summary") or {}, d.get("skus") or [], d.get("orders") or []
    if not s.get("ordersWaiting"):
        return ("Every open store order can be filled from stock on hand or inbound stock that has already arrived. Nothing is waiting on a truck.", "", "", False)
    lead = (f"<strong>{fmt(s.get('ordersWaiting'))}</strong> open store orders ({fmt(s.get('baskets'))} baskets, {money(s.get('value'))}) across "
            f"<strong>{fmt(s.get('stores'))}</strong> stores can\u2019t ship from stock on hand: they need {fmt(s.get('skus'))} SKUs whose shelves are below the "
            f"open-order demand. That stock is on inbound trucks \u2014 <strong>{fmt(s.get('overdueTrucks'))}</strong> of the {fmt(s.get('inTransitTrucks'))} in transit are "
            f"already past their ETA ({fmt(s.get('overdueTrucksForShortParts'))} of them carry these SKUs). First shelf runs short {esc(day(s.get('firstShortDate')))}.")
    sku_rows = []
    for k in skus:
        trucks = k.get("inboundTrucks") or []
        units = sum(num(t.get("units")) for t in trucks)
        overdue = len([t for t in trucks if t.get("late") and "past its ETA" in str(t.get("status"))])
        sku_rows.append(f"<tr><td><strong>{esc(k.get('name'))}</strong></td><td class=num>{fmt(k.get('onHand'))}</td><td class=num>{fmt(k.get('openOrderDemand'))}</td>"
                        f"<td class=num>{fmt(k.get('ordersWaiting'))}</td><td>{esc(day(k.get('firstShortDate')))}</td>"
                        f"<td>{fmt(units)} units on {len(trucks)} trucks" + (f' <span class="tag red">{overdue} past ETA</span>' if overdue else "") + "</td></tr>")
    sku_t = ("<thead><tr><th>SKU (part)</th><th class=num>On hand</th><th class=num>Open-order demand</th><th class=num>Orders waiting</th>"
             f"<th>Runs short</th><th>Inbound on the way</th></tr></thead><tbody>{''.join(sku_rows)}</tbody>")
    ord_rows = []
    for o in orders:
        sp = o.get("shortParts") or []
        w = sp[0] if sp else {}
        more = f" +{len(sp) - 1}" if len(sp) > 1 else ""
        ord_rows.append(f"<tr><td>{esc(o.get('store'))}</td><td>{esc(day(o.get('committedShip')))}" + (' <span class="tag red">overdue</span>' if o.get("overdue") else "") +
                        f"</td><td class=num>{fmt(o.get('baskets'))}</td><td class=num>{money(o.get('value'))}</td><td>{', '.join(esc(p.get('name')) for p in sp)}</td>"
                        f"<td>{esc(w.get('truckStatus') or '')}{more}</td></tr>")
    ord_t = ("<thead><tr><th>Store</th><th>Committed ship</th><th class=num>Baskets</th><th class=num>Value</th><th>Short of</th><th>Waiting on</th></tr></thead>"
             f"<tbody>{''.join(ord_rows)}</tbody>")
    return lead, sku_t, ord_t, True


OPT_NAMES = {"wait": "Wait", "reorder": "Reorder", "rush": "Rush"}


def render_options(d):
    """Per short SKU: the options (wait / reorder / rush) with date, spend, orders on time and break-even; same HTML as app.js."""
    out = []
    for k in d.get("skus") or []:
        op = k.get("options") or {}
        lst = op.get("list") or []
        if not lst:
            continue
        rec = next((x for x in lst if x.get("kind") == op.get("recommended")), None) or {}
        delay = fmt(op.get("whatIfDelayDays"))
        rows = []
        for x in lst:
            is_rec = x.get("kind") == op.get("recommended")
            sav = fmt(x.get("savable"))
            be = x.get("breakEvenDelayDays")
            note = x.get("spendNote") or ""
            rows.append(f'<tr{" class=rec" if is_rec else ""}><td><strong>{esc(x.get("label"))}</strong>' + (' <span class="tag green">recommended</span>' if is_rec else "") +
                        f'<div class="hint">{esc(x.get("arrivesNote"))}</div></td>'
                        f'<td>{esc(day(x.get("arrives")) or "on the road")}</td>'
                        f'<td class=num>{money(x.get("extraSpendUsd"))}' + (f'<div class="hint">{esc(note)}</div>' if note and x.get("kind") != "wait" else "") + "</td>"
                        f'<td class=num>{fmt(x.get("onTimeBestCase"))} of {sav}</td>'
                        f'<td class=num>{fmt(x.get("onTimeIfLate"))} of {sav}<div class="hint">{money(x.get("lateValueIfLate"))} late</div></td>'
                        f'<td>{"&mdash;" if x.get("kind") == "wait" else (esc(fmt(be)) + "+ days" if be not in (None, "") else "not within 21 days")}</td></tr>')
        curve = op.get("curve") or []
        kinds = [x.get("kind") for x in lst]
        if curve and any(len({pt.get(kd) for kd in kinds}) > 1 for pt in curve):
            cl = " | ".join(f'{esc(OPT_NAMES.get(kd, kd))} ' + " &middot; ".join(fmt(pt.get(kd)) for pt in curve) for kd in kinds)
            ctext = f"Orders on time as the late trucks slip 0 to {len(curve) - 1} more days: {cl}"
        else:
            ctext = f"Every option keeps the same {fmt(lst[0].get('onTimeIfLate'))} orders on time even if the late trucks slip {len(curve) - 1 if curve else 0} more days."
        out.append(f'<div class="opt"><p class="opt-h"><strong>{esc(k.get("name"))}</strong>: {fmt(op.get("shortfallUnits"))} units short &middot; '
                   f'<span class="tag green">Do: {esc(rec.get("label"))}</span></p>'
                   f'<p class="defs">{esc(op.get("why"))}</p>'
                   '<div class="table-wrap"><table class="tbl" aria-label="Options for ' + esc(k.get("name")) + '"><thead><tr><th>Option</th><th>Stock here</th>'
                   '<th class=num>Extra spend</th><th class=num>On time, late trucks come tomorrow</th>'
                   f'<th class=num>On time, they take {delay} more days</th><th>Beats waiting if they slip</th></tr></thead>'
                   f'<tbody>{"".join(rows)}</tbody></table></div>'
                   f'<p class="hint curve">{ctext}</p></div>')
    return "".join(out), bool(out)


def _safe(fn, *a):
    """One section that fails to render (odd data) leaves its element as it was; the rest of the page still fills."""
    try:
        return fn(*a)
    except Exception as e:  # noqa: BLE001 - a bad section must never take the whole page back to the sign-in form
        return _Fail(type(e).__name__)


class _Fail(str):
    pass


def _fill(page, el_id, inner, misses):
    """Replace the content of the one element with id=el_id (a leaf in index.html: no nested tag of its own kind)."""
    if isinstance(inner, _Fail):
        misses.append(f"{el_id}:{inner}")
        return page
    pat = re.compile(r'(<(\w+)\b[^>]*\bid="' + re.escape(el_id) + r'"[^>]*>)(.*?)(</\2>)', re.S)
    new, n = pat.subn(lambda mt: mt.group(1) + inner + mt.group(4), page, count=1)
    if n != 1:
        misses.append(el_id)
    return new


def _sub(page, old, new, misses, name):
    if old not in page:
        misses.append(name)
        return page
    return page.replace(old, new, 1)


LOGIN_RE = re.compile(r'<div id="login" class="login" hidden>.*?</form>\s*</div>', re.S)
LOGIN_STUB = ('<div id="login" class="login" hidden><form id="loginForm"><input id="user" type="hidden">'
              '<input id="pass" type="hidden"><p id="loginErr" class="err" role="alert"></p></form></div>')
IRIS_BI_LINK = re.compile(r'<a href="/csp/sc/[^"]*">IRIS BI dashboard</a>')


def banner(rendered_at):
    return ('<div role="note" id="demoBanner" style="background:#fff4d6;color:#3d2c00;border-bottom:1px solid #e8c766;padding:8px 14px;'
            'font:14px/1.4 system-ui,sans-serif;text-align:center">Live online demo of Warehouse Monday on InterSystems Supply Chain Orchestrator, '
            'no sign-in. Shared sandbox: every number below comes from the running SCO container (this page was put together on the server at '
            f'{esc(rendered_at)} UTC and refreshes from the same API when JavaScript runs). Write-backs (draft PO, close issue) are real SCO writes, '
            'made as a limited demo user, and the data resets every 6 hours.</div>')


def render_page(template, monday, outlook=None, lot=None, rendered_at=None):
    """template: index.html as served by the app (str). Returns (html, misses): misses lists anything not found."""
    misses = []
    m = monday or {}
    page = template
    # asset paths absolute, so the same page can also be served at "/"
    page = _sub(page, 'href="app.css"', 'href="/crunchco/app.css"', misses, "css")
    page = _sub(page, '<script src="app.js"', '<script src="/crunchco/demo-boot.js"></script>\n<script src="/crunchco/app.js"', misses, "js")
    rendered_at = rendered_at or datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%d %H:%M")
    page = _sub(page, "<body>", "<body>\n" + banner(rendered_at), misses, "body")
    page = _sub(page, '<main id="app" hidden>', '<main id="app">', misses, "main")
    page = _sub(page, '<button class="btn ghost" id="logout">', '<button class="btn ghost" id="logout" hidden>', misses, "logout")
    page, n = LOGIN_RE.subn(LOGIN_STUB, page, count=1)
    if n != 1:
        misses.append("login")
    page = _sub(page, '<div id="loading" class="loading">Loading the warehouse&hellip;</div>', '<div id="loading" class="loading" hidden></div>', misses, "loading")
    page, n = IRIS_BI_LINK.subn('The IRIS BI dashboard opens in a local install (the online demo exposes only this page and its API). '
                                '<a href="https://public.tableau.com/app/profile/swift.bot.labs/viz/WarehouseMonday-Samssuppliercalls/Samssuppliercalls">'
                                "Sam's supplier calls on Tableau Public</a>", page, count=1)
    if n != 1:
        misses.append("footer")

    h = m.get("humidity") or {}
    if not isinstance(h, dict):
        h = {}
    demo = h.get("mode") == "demo"

    def head_asof():
        return f"Data as of <strong>{esc(m.get('asOfLabel'))}" + (f", {esc(str(h.get('fetchedAt'))[11:16])}" if demo and h.get("fetchedAt") else "") + "</strong>"

    def head_weather():
        if not h.get("fetchedAt"):
            return "No weather yet"
        if demo:
            return "Weather: <strong>demo replay</strong> (real Dec 2020 history, re-dated to this week)"
        return ("Weather: <strong>" + ("live Open-Meteo" if h.get("source") == "live" else "recorded file (Open-Meteo offline)") +
                f"</strong>, fetched {esc(str(h.get('fetchedAt')).replace('T', ' '))} ET")

    def split(fn, n, *a):
        out = _safe(fn, *a)
        return [out] * n if isinstance(out, _Fail) else list(out)

    page = _fill(page, "asof", _safe(head_asof), misses)
    page = _fill(page, "weatherMeta", _safe(head_weather), misses)
    page = _fill(page, "weatherMode", "Use live weather" if demo else "Use demo weather", misses)
    page = _fill(page, "kpis", _safe(render_kpis, m), misses)
    page = _fill(page, "actions", _safe(render_actions, m), misses)
    page = _fill(page, "lateTrucks", _safe(render_late_trucks, m.get("lateTrucks")), misses)
    page = _fill(page, "supChart", _safe(render_suppliers_table, m.get("suppliers")), misses)
    page = _fill(page, "supWeeks", _safe(render_weeks, m.get("supplierWeeks")), misses)
    for el, v in zip(("humHint", "humChart", "humIssues"), split(render_humidity, 3, h)):
        page = _fill(page, el, v, misses)
    for el, v in zip(("stockHint", "stockTable"), split(render_stock, 2, m.get("inventory") or {}, m)):
        page = _fill(page, el, v, misses)
    for el, v in zip(("ordSummary", "ordTable"), split(render_orders, 2, m.get("lateOrders") or {})):
        page = _fill(page, el, v, misses)
    page = _fill(page, "revChart", _safe(render_revenue, m.get("revenue")), misses)
    page = _fill(page, "intOut", _safe(render_integration, m.get("integration") or {}), misses)
    page = _fill(page, "fefoItem", _safe(render_fefo_items, (m.get("inventory") or {}).get("items")), misses)
    page = _fill(page, "fefoOut", _safe(render_fefo, lot), misses)
    if outlook is not None:
        lead, skus, orders, show = split(render_outlook, 4, outlook)
        page = _fill(page, "outLead", lead, misses)
        page = _fill(page, "outSkus", skus, misses)
        page = _fill(page, "outOrders", orders, misses)
        if show is True:
            page = _sub(page, '<h3 class="subh" id="outOrdersH" hidden>', '<h3 class="subh" id="outOrdersH">', misses, "outOrdersH")
        opts, oshow = split(render_options, 2, outlook)
        page = _fill(page, "outOpts", opts, misses)
        if oshow is True:
            page = _sub(page, '<h3 class="subh" id="outOptH" hidden>', '<h3 class="subh" id="outOptH">', misses, "outOptH")
    return page, misses
