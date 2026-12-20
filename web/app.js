/* CrunchCo Warehouse Monday: one screen over the SCO KPIs, issues and the FEFO lot API.
   No framework and no CDN; charts are inline SVG. All data text is escaped before rendering. */
(function () {
  "use strict";
  var API = "/crunchco/api";
  var auth = null;
  try { auth = sessionStorage.getItem("crunchcoAuth"); } catch (e) { auth = null; }

  var $ = function (id) { return document.getElementById(id); };
  var esc = function (v) {
    return String(v == null ? "" : v).replace(/[&<>"']/g, function (c) {
      return { "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" }[c];
    });
  };
  var fmt = function (n, d) { return Number(n || 0).toLocaleString("en-US", { maximumFractionDigits: d || 0 }); };
  var money = function (n) { return "$" + fmt(n); };
  var day = function (iso) {
    if (!iso) return "";
    var d = new Date(iso.slice(0, 10) + "T12:00:00");
    return d.toLocaleDateString("en-US", { month: "short", day: "numeric" });
  };

  function api(path, opts) {
    opts = opts || {};
    opts.headers = Object.assign({ Accept: "application/json" }, opts.headers || {});
    if (auth) opts.headers.Authorization = "Basic " + auth;
    return fetch(API + path, opts).then(function (r) {
      if (r.status === 401) { showLogin("Sign-in failed or expired."); throw new Error("401"); }
      return r.json().then(function (body) { return { status: r.status, body: body }; });
    });
  }

  function showLogin(msg) {
    $("loading").hidden = true;
    $("app").hidden = true;
    $("login").hidden = false;
    $("loginErr").textContent = msg || "";
    $("user").focus();
  }

  $("loginForm").addEventListener("submit", function (ev) {
    ev.preventDefault();
    auth = btoa(unescape(encodeURIComponent($("user").value + ":" + $("pass").value)));
    $("pass").value = "";
    api("/health").then(function (r) {
      if (r.status !== 200) throw new Error("health " + r.status);
      try { sessionStorage.setItem("crunchcoAuth", auth); } catch (e) { /* private mode */ }
      $("login").hidden = true;
      load();
    }).catch(function (e) { if (e.message !== "401") showLogin("Could not reach the API."); });
  });

  $("logout").addEventListener("click", function () {
    auth = null;
    try { sessionStorage.removeItem("crunchcoAuth"); } catch (e) { /* ignore */ }
    showLogin("");
  });

  /* weather: refresh in the current mode, or switch between the demo replay and live Open-Meteo */
  function weatherCall(b, query, label) {
    b.disabled = true; b.textContent = "Working\u2026";
    api("/humidity/refresh" + query, { method: "POST" }).then(function (r) {
      b.textContent = r.status === 200 ? "Done" : (r.body.error ? r.body.error.message : "Failed");
      return load();
    }).catch(function () { b.textContent = "Failed"; })
      .then(function () { setTimeout(function () { b.disabled = false; b.textContent = label(); }, 2500); });
  }
  function modeLabel() { return weatherMode() === "demo" ? "Use live weather" : "Use demo weather"; }
  function weatherMode() { var m = window.__monday; return (m && m.humidity && m.humidity.mode) || "demo"; }
  $("refreshWeather").addEventListener("click", function () {
    weatherCall($("refreshWeather"), "", function () { return "Refresh weather"; });
  });
  $("weatherMode").addEventListener("click", function () {
    weatherCall($("weatherMode"), "?mode=" + (weatherMode() === "demo" ? "live" : "demo"), modeLabel);
  });

  function load() {
    return api("/monday").then(function (r) {
      if (r.status !== 200) throw new Error((r.body.error && r.body.error.message) || ("HTTP " + r.status));
      render(r.body);
      $("loading").hidden = true;
      $("app").hidden = false;
      loadOutlook();
    }).catch(function (e) {
      if (e.message !== "401") { $("loading").textContent = "Could not load the dashboard: " + e.message; }
    });
  }

  /* the shortage outlook is its own endpoint (a projection over open orders), fetched after the dashboard
     so it never blocks the main view; a failure leaves a hint, not a broken page */
  function loadOutlook() {
    return api("/outlook").then(function (r) {
      if (r.status === 200) { renderOutlook(r.body); } else { outlookHint("Outlook unavailable."); }
    }).catch(function () { outlookHint("Outlook unavailable."); });
  }
  function outlookHint(msg) { if ($("outLead")) $("outLead").innerHTML = '<span class="hint">' + esc(msg) + "</span>"; }

  /* ---------- rendering ---------- */
  function render(m) {
    window.__monday = m;
    var h = m.humidity || {};
    var demo = h.mode === "demo";
    $("asof").innerHTML = "Data as of <strong>" + esc(m.asOfLabel) + (demo && h.fetchedAt ? ", " + esc(h.fetchedAt.slice(11, 16)) : "") + "</strong>";
    $("weatherMeta").innerHTML = !h.fetchedAt ? "No weather yet"
      : demo ? "Weather: <strong>demo replay</strong> (real Dec 2020 history, re-dated to this week)"
      : "Weather: <strong>" + (h.source === "live" ? "live Open-Meteo" : "recorded file (Open-Meteo offline)") + "</strong>, fetched " + esc(h.fetchedAt.replace("T", " ")) + " ET";
    $("weatherMeta").title = demo
      ? "Real hourly Open-Meteo history for the warehouse, 8-14 Dec 2020, moved to 8-14 Dec 2026 so it lines up with the data snapshot. The clock is set to Fri 11 Dec 2026 07:00."
      : "Today's real forecast. Stock and order data stay at their snapshot date.";
    $("weatherMode").textContent = modeLabel();
    renderKpis(m);
    renderActions(m.actions || []);
    renderSuppliers(m.suppliers || [], kpi(m, "SupplierOnTimeDelivery"), kpi(m, "SupplierNeedDateMet"), m.supplierWeeks || []);
    renderLateTrucks(m.lateTrucks);
    renderHumidity(h);
    renderStock(m.inventory || {}, m);
    renderOrders(m.lateOrders || {});
    renderRevenue(m.revenue || []);
    fillFefoItems(m.inventory && m.inventory.items || []);
    renderIntegration(m.integration || {});
  }

  /* production errors grouped by item and error type (community idea DPI-I-772) */
  function renderIntegration(ig) {
    var msgs = ig.messages || { total: 0, errors: 0 };
    var head = '<div class="ord-summary">' +
      '<span class="tag ' + (ig.errors ? "red" : "green") + '">' + fmt(ig.errors || 0) + " error" + (ig.errors === 1 ? "" : "s") + "</span>" +
      '<span class="tag ' + (ig.warnings ? "amber" : "neutral") + '">' + fmt(ig.warnings || 0) + " warning" + (ig.warnings === 1 ? "" : "s") + "</span>" +
      '<span class="tag neutral">' + fmt(msgs.total) + " messages, " + fmt(msgs.errors) + " failed</span></div>";
    var groups = ig.groups || [];
    if (!groups.length) { $("intOut").innerHTML = head + '<p class="hint">Nothing logged. The weather feed and SCO\u2019s own production items are running clean.</p>'; return; }
    $("intOut").innerHTML = head + '<ul class="issues">' + groups.map(function (g) {
      return '<li><span class="tag ' + (g.severity === "Error" ? "red" : "amber") + '">' + esc(g.count) + "\u00d7 " + esc(g.severity) + "</span> <strong>" + esc(g.item) + "</strong>: " +
        '<span title="' + esc(g.example) + '">' + esc(g.signature) + "</span></li>";
    }).join("") + "</ul>";
  }

  function kpi(m, name) { return (m.kpis || []).filter(function (k) { return k.name === name; })[0] || {}; }

  var KPI_VIEW = [
    { name: "SupplierOnTimeDelivery", label: "Suppliers kept their promise", unit: "%", link: "#suppliers", foot: function (k) { return k.details ? fmt(k.details.rawValue) + " of " + fmt(k.details.baseValue) + " deliveries came by the date the supplier committed" : ""; }, thr: function (k) { return "watch < " + k.watching + "%, act < " + k.warning + "%"; } },
    { name: "SupplierNeedDateMet", label: "Deliveries by our need date", unit: "%", link: "#suppliers", foot: function (k) { return k.details ? fmt(k.details.rawValue) + " of " + fmt(k.details.baseValue) + " came by the date our purchase order asked for" : ""; }, thr: function (k) { return "watch < " + k.watching + "%, act < " + k.warning + "%"; } },
    { name: "ExpiringInventoryPct", label: "Stock too old to ship to stores", unit: "%", link: "#stock", foot: function (k, m) { return k.details ? fmt(k.details.rawValue) + " of " + fmt(k.details.baseValue) + " units expire before " + day(m.shipCutoff) + " (stores need " + m.minShelfLifeDays + " days)" : ""; }, thr: function (k) { return "watch \u2265 " + k.watching + "%"; } },
    { name: "LateSalesOrders", label: "Late store orders", unit: "", link: "#orders", foot: function (k, m) { return fmt(m.lateOrders.overdueCount) + " not shipped, " + fmt(m.lateOrders.inTransitLateCount) + " arriving late"; }, thr: function (k) { return "SCO issues"; } },
    { name: "InboundShipmentsLate", label: "Inbound arriving late", unit: "", link: "#suppliers", foot: function () { return "trucks on the road, past the date we asked for"; }, thr: function () { return "SCO issues"; } },
    { name: "WarehouseDampRisk", label: "Dock humidity, next 48 h", unit: "%", link: "#humidity", foot: function (k, m) { return "highest est. RH at the " + m.humidity.dockTempC + "\u00b0C dock; alert at " + m.humidity.threshold + "%"; }, thr: function (k) { return "act \u2265 " + k.warning + "%"; } }
  ];

  /* a percentage KPI with SCO's counts is shown to one decimal (994 / 1,667 = 59.6%); SCO rounds the value itself */
  function pct1(k, v) {
    if (v.unit === "%" && k.details && k.details.baseValue) return Math.round(1000 * k.details.rawValue / k.details.baseValue) / 10;
    return k.value;
  }

  function renderKpis(m) {
    $("kpis").innerHTML = KPI_VIEW.map(function (v) {
      var k = kpi(m, v.name);
      if (k.value === undefined) return "";
      var status = k.status || "neutral";
      var word = { red: "Act", amber: "Watch", green: "OK", neutral: "" }[status];
      return '<a class="kpi ' + esc(status) + '" href="' + v.link + '" title="SCO Business KPI ' + esc(k.name) + '">' +
        '<div class="label">' + esc(v.label) + "</div>" +
        '<div class="value">' + (k.value === null ? "&ndash;" : esc(fmt(pct1(k, v), 1))) + (v.unit ? "<small>" + v.unit + "</small>" : "") + "</div>" +
        '<div class="foot"><span>' + esc(v.foot(k, m)) + "</span>" + (word ? '<span class="tag ' + esc(status) + '">' + word + "</span>" : "") + "</div>" +
        "</a>";
    }).join("");
  }

  function renderActions(list) {
    $("actions").innerHTML = list.map(function (a, i) {
      return '<li class="action sev' + esc(a.severity) + '"><span class="n">' + esc(a.rank) + "</span>" +
        '<div class="body"><a href="' + esc(a.link || "#") + '"><div class="area">' + esc(a.area) + '</div><div class="t">' + esc(a.title) + '</div><div class="d">' + esc(a.detail) + "</div>" +
        (a.items && a.items.length ? "<ul>" + a.items.map(function (t) { return "<li>" + esc(t) + "</li>"; }).join("") + "</ul>" : "") + "</a>" +
        costHtml(a.cost) + writeBackHtml(a, i) + "</div></li>";
    }).join("") || '<li class="hint">Nothing urgent. Enjoy the coffee.</li>';
    window.__actions = list;
  }

  /* ---------- what waiting costs: units, money and the deadline, with the arithmetic ---------- */
  function when(c) {
    if (!c.deadline) return "";
    if (c.today) return "Today";
    var t = c.deadline.length > 10 ? " " + c.deadline.slice(11, 16) : "";
    var d = new Date(c.deadline.slice(0, 10) + "T12:00:00");
    var wd = d.toLocaleDateString("en-US", { weekday: "short" });
    return (c.overdue ? "Overdue since " : "") + wd + " " + day(c.deadline) + t;
  }
  function costHtml(c) {
    if (!c || c.error) return "";
    var parts = [
      '<span class="cv"><b>' + esc(fmt(c.units)) + "</b> " + esc(c.unitLabel) + "</span>",
      c.usd === null ? '<span class="cv muted">' + esc(c.usdLabel) + "</span>" : '<span class="cv"><b>' + esc(money(c.usd)) + "</b> " + esc(c.usdLabel) + "</span>"
    ];
    if (c.deadline || c.deadlineLabel) {
      parts.push('<span class="cv when' + (c.overdue ? " overdue" : c.today ? " today" : "") + '">' + (c.deadline ? "<b>" + esc(when(c)) + ":</b> " : "") + esc(c.deadlineLabel) + "</span>");
    }
    return '<div class="cost" title="' + esc((c.math || []).join("\n")) + '"><span class="ck">If it waits</span>' + parts.join("") + "</div>" +
      '<details class="cost-math"><summary>How it adds up</summary>' + (c.ifWait ? "<p>" + esc(c.ifWait) + "</p>" : "") +
      "<ul>" + (c.math || []).map(function (t) { return "<li>" + esc(t) + "</li>"; }).join("") + "</ul></details>";
  }

  /* ---------- write-back: decisions go into SCO through SCO's own APIs ---------- */
  function writeBackHtml(a, i) {
    var h = "";
    if (a.act && a.act.kind === "closeIssue") {
      h += '<button type="button" class="btn small" data-wb="close" data-a="' + i + '">' + esc(a.act.label) + "</button>";
    }
    (a.drafts || []).forEach(function (d, j) {
      if (!d.existing && d.verdict === "covered") {
        h += '<div class="covered">No PO needed for ' + esc(d.name) + ": " + esc((d.recheck || {}).summary) + "</div>";
      } else if (d.existing) {
        h += '<div class="done">Draft PO <code>' + esc(d.existing.uid) + "</code> is in SCO: " + esc(fmt(d.existing.quantity)) + " &times; " + esc(d.name) +
          " from " + esc(d.existing.supplier) + ", for " + esc(day(d.existing.requestedDelivery)) + "</div>";
      } else {
        h += '<button type="button" class="btn small ghost" data-wb="draft" data-a="' + i + '" data-d="' + j + '">Draft PO: ' + esc(fmt(d.quantity)) + " &times; " + esc(d.name) + "</button>" +
          (d.recheck ? '<p class="hint recheck">' + esc(d.recheck.summary) + "</p>" : "");
      }
    });
    return h ? '<div class="wb" id="wb' + i + '">' + h + '<div class="wb-panel" hidden></div></div>' : "";
  }

  function confirmPanel(box, text, note, okLabel, onOk) {
    var panel = box.querySelector(".wb-panel");
    panel.innerHTML = '<p class="wb-text">' + text + "</p>" +
      (note !== null ? '<label class="wb-label">Resolution note (saved in SCO)<textarea maxlength="400" rows="2">' + esc(note) + "</textarea></label>" : "") +
      '<div class="wb-buttons"><button type="button" class="btn small" data-ok>' + esc(okLabel) + '</button> <button type="button" class="btn small ghost" data-cancel>Cancel</button></div>' +
      '<p class="wb-msg" role="status" aria-live="polite"></p>';
    panel.hidden = false;
    panel.querySelector("[data-cancel]").onclick = function () { panel.hidden = true; panel.innerHTML = ""; };
    panel.querySelector("[data-ok]").onclick = function () {
      var ta = panel.querySelector("textarea");
      var ok = panel.querySelector("[data-ok]");
      ok.disabled = true; ok.textContent = "Writing to SCO\u2026";
      onOk(ta ? ta.value.trim() : null, panel.querySelector(".wb-msg"), ok);
    };
    var focus = panel.querySelector("textarea") || panel.querySelector("[data-ok]");
    if (focus) focus.focus();
  }

  function writeBack(path, body, msg, ok, okText) {
    api(path, { method: "POST", headers: { "Content-Type": "application/json" }, body: JSON.stringify(body) }).then(function (r) {
      if (r.status === 200 || r.status === 201) {
        msg.className = "wb-msg ok";
        msg.textContent = okText(r.body);
        setTimeout(load, 2200);
      } else {
        msg.className = "wb-msg err";
        msg.textContent = (r.body && r.body.error ? r.body.error.message + " (" + r.body.error.code + ")" : "Failed (HTTP " + r.status + ")");
        ok.disabled = false; ok.textContent = "Try again";
        // the server re-checked and the numbers moved: show the fresh proposal
        if (r.status === 409 && r.body && r.body.error && /^(STALE_PROPOSAL|COVERED_BY_INBOUND)$/.test(r.body.error.code)) { ok.hidden = true; setTimeout(load, 4000); }
      }
    }).catch(function (e) {
      if (e.message !== "401") { msg.className = "wb-msg err"; msg.textContent = "Could not reach the API."; ok.disabled = false; ok.textContent = "Try again"; }
    });
  }

  $("actions").addEventListener("click", function (ev) {
    var b = ev.target.closest("button[data-wb]");
    if (!b) return;
    var a = (window.__actions || [])[+b.getAttribute("data-a")];
    if (!a) return;
    var box = b.closest(".wb");
    if (b.getAttribute("data-wb") === "close") {
      confirmPanel(box, "This closes SCO issue <code>" + esc(a.act.issueId) + "</code> in Issue Management, with your note and your user name. It can't be reopened from this page.",
        a.act.note, "Close the SCO issue", function (note, msg, ok) {
          if (!note) { msg.className = "wb-msg err"; msg.textContent = "Write a short note first."; ok.disabled = false; ok.textContent = "Close the SCO issue"; return; }
          writeBack("/actions/close-issue", { issueId: a.act.issueId, note: note }, msg, ok, function (r) {
            return r.result === "alreadyClosed" ? "It was already closed in SCO." : "Closed in SCO (" + r.issue.resolutionType + "). The list updates in a moment.";
          });
        });
    } else {
      var d = a.drafts[+b.getAttribute("data-d")];
      confirmPanel(box, "This creates a <strong>draft</strong> purchase order <code>" + esc(d.uid) + "</code> in SCO: " + esc(fmt(d.quantity)) + " &times; " + esc(d.name) +
        " (what is still missing to the minimum on the requested day, rounded up to 10) from <strong>" + esc(d.supplier) + "</strong>, the supplier that keeps its delivery promises best (" + esc(fmt(d.supplierKeptPct, 1)) + "%), requested for " +
        esc(day(d.requestedDelivery)) + ", about " + esc(money(d.value)) + ". It stays a draft until a buyer releases it. " +
        "Before it writes, the server checks stock, open orders and truck ETAs again and writes nothing if the numbers moved.", null, "Create the draft PO", function (note, msg, ok) {
          writeBack("/actions/draft-po", { item: d.item, expectQuantity: d.quantity }, msg, ok, function (r) {
            return (r.result === "alreadyDrafted" ? "Already in SCO: " : "Created in SCO: ") + r.purchaseOrder.uid + " (" + r.purchaseOrder.status + ")." +
              (r.recheck ? " " + r.recheck.summary : "");
          });
        });
    }
  });

  /* horizontal bar chart with threshold lines */
  function hbars(el, rows, o) {
    var W = 520, rowH = 30, left = o.left || 170, right = o.right || 60, top = 18;
    var H = top + rows.length * rowH + 8;
    var max = o.max || Math.max.apply(null, rows.map(function (r) { return r.value; }).concat([1]));
    var x = function (v) { return left + (W - left - right) * v / max; };
    var s = '<svg viewBox="0 0 ' + W + " " + H + '" role="img" aria-label="' + esc(o.aria) + '">';
    (o.thresholds || []).forEach(function (t) {
      s += '<line class="thr" x1="' + x(t.v) + '" x2="' + x(t.v) + '" y1="10" y2="' + (H - 4) + '"/>' +
        '<text x="' + x(t.v) + '" y="9" text-anchor="middle">' + esc(t.label) + "</text>";
    });
    rows.forEach(function (r, i) {
      var y = top + i * rowH;
      s += '<text class="lbl" x="' + (left - 8) + '" y="' + (y + 17) + '" text-anchor="end">' + esc(r.label) + "</text>";
      s += '<rect x="' + left + '" y="' + (y + 5) + '" width="' + Math.max(1, x(r.value) - left) + '" height="18" rx="3" fill="' + r.color + '"/>';
      s += '<text class="val" x="' + (x(r.value) + 6) + '" y="' + (y + 18) + '">' + esc(r.text) + "</text>";
    });
    el.innerHTML = s + "</svg>";
  }

  /* both on-time measures per supplier: kept its promise (lead, solid) and met our need (outline) */
  function renderSuppliers(rows, k, kn, weeks) {
    var warn = k.warning || 80, watch = k.watching || 90;
    rows = rows.slice().sort(function (a, b) { return a.keptPct1 - b.keptPct1; });
    var W = 520, rowH = 44, left = 150, right = 70, top = 18, H = top + rows.length * rowH + 6;
    var x = function (v) { return left + (W - left - right) * v / 100; };
    var col = function (v) { return v < warn ? "var(--red)" : v < watch ? "var(--amber)" : "var(--green)"; };
    var s = '<svg viewBox="0 0 ' + W + " " + H + '" role="img" aria-label="Supplier on-time delivery: kept its promise and met our need, by supplier">';
    [{ v: warn, label: warn + "%" }, { v: watch, label: watch + "%" }].forEach(function (t) {
      s += '<line class="thr" x1="' + x(t.v) + '" x2="' + x(t.v) + '" y1="10" y2="' + (H - 4) + '"/><text x="' + x(t.v) + '" y="9" text-anchor="middle">' + esc(t.label) + "</text>";
    });
    rows.forEach(function (r, i) {
      var y = top + i * rowH;
      s += '<text class="lbl" x="' + (left - 8) + '" y="' + (y + 16) + '" text-anchor="end">' + esc(r.supplier) + "</text>";
      s += '<text x="' + (left - 8) + '" y="' + (y + 30) + '" text-anchor="end">' + esc(fmt(r.delivered)) + " deliveries</text>";
      s += '<rect x="' + left + '" y="' + (y + 5) + '" width="' + Math.max(1, x(r.keptPct1) - left) + '" height="15" rx="3" fill="' + col(r.keptPct1) + '"><title>Kept its promise: ' + esc(fmt(r.kept)) + " of " + esc(fmt(r.delivered)) + "</title></rect>";
      s += '<text class="val" x="' + (x(r.keptPct1) + 6) + '" y="' + (y + 17) + '">' + esc(fmt(r.keptPct1, 1)) + "% kept</text>";
      s += '<rect x="' + left + '" y="' + (y + 23) + '" width="' + Math.max(1, x(r.needPct1) - left) + '" height="11" rx="3" fill="none" stroke="' + col(r.needPct1) + '" stroke-width="1.5"><title>Met our need: ' + esc(fmt(r.needMet)) + " of " + esc(fmt(r.delivered)) + "</title></rect>";
      s += '<text x="' + (x(r.needPct1) + 6) + '" y="' + (y + 33) + '">' + esc(fmt(r.needPct1, 1)) + "% need</text>";
    });
    $("supChart").innerHTML = s + "</svg>";
    $("supWeeks").innerHTML = (weeks || []).length ? "<thead><tr><th>Delivery week</th>" + weeks.map(function (w) { return "<th class=num>" + esc(w.week.replace(/^(\d{4})W/, "wk ")) + "</th>"; }).join("") + "</tr></thead><tbody>" +
      "<tr><td>Kept its promise</td>" + weeks.map(function (w) { return '<td class="num">' + esc(w.keptPct) + "%</td>"; }).join("") + "</tr>" +
      "<tr><td>Met our need</td>" + weeks.map(function (w) { return '<td class="num">' + esc(w.needPct) + "%</td>"; }).join("") + "</tr>" +
      "<tr><td class=hint>Deliveries</td>" + weeks.map(function (w) { return '<td class="num hint">' + esc(fmt(w.delivered)) + "</td>"; }).join("") + "</tr></tbody>" : "";
  }

  /* the 23-vs-27 reconciliation: the same in-transit trucks, two dates */
  function renderLateTrucks(lt) {
    var el = $("lateTrucks");
    if (!el) return;
    if (!lt) { el.innerHTML = ""; return; }
    el.innerHTML = "<strong>Late trucks, two ways.</strong> " +
      "<strong>" + fmt(lt.pastNeedDate) + "</strong> are in transit past the date we asked for (our PO date) — the “Inbound arriving late” KPI above. " +
      "<strong>" + fmt(lt.pastPromise) + "</strong> are past the date the supplier promised — the trucks the calls are about. " +
      "<strong>" + fmt(lt.both) + "</strong> are both; they differ because the date we asked for and the date the supplier promised are rarely the same day " +
      "(" + fmt(lt.needOnly) + " late to us but still within the supplier’s promise, " + fmt(lt.promiseOnly) + " past the promise but within our date).";
  }

  /* shortage outlook: open orders that can't ship from stock on hand, and the truck each waits on */
  function renderOutlook(d) {
    var s = d.summary || {}, skus = d.skus || [], orders = d.orders || [];
    if (!s.ordersWaiting) {
      $("outLead").innerHTML = "Every open store order can be filled from stock on hand or inbound stock that has already arrived. Nothing is waiting on a truck.";
      $("outSkus").innerHTML = ""; $("outOrders").innerHTML = ""; $("outOrdersH").hidden = true;
      $("outOpts").innerHTML = ""; $("outOptH").hidden = true;
      return;
    }
    $("outLead").innerHTML = "<strong>" + fmt(s.ordersWaiting) + "</strong> open store orders (" + fmt(s.baskets) +
      " baskets, " + money(s.value) + ") across <strong>" + fmt(s.stores) + "</strong> stores can’t ship from stock on hand: they need " +
      fmt(s.skus) + " SKUs whose shelves are below the open-order demand. That stock is on inbound trucks — <strong>" +
      fmt(s.overdueTrucks) + "</strong> of the " + fmt(s.inTransitTrucks) + " in transit are already past their ETA (" +
      fmt(s.overdueTrucksForShortParts) + " of them carry these SKUs). First shelf runs short " + esc(day(s.firstShortDate)) + ".";
    // SKU table
    $("outSkus").innerHTML = "<thead><tr><th>SKU (part)</th><th class=num>On hand</th><th class=num>Open-order demand</th>" +
      "<th class=num>Orders waiting</th><th>Runs short</th><th>Inbound on the way</th></tr></thead><tbody>" +
      skus.map(function (k) {
        var units = (k.inboundTrucks || []).reduce(function (a, t) { return a + (t.units || 0); }, 0);
        var overdue = (k.inboundTrucks || []).filter(function (t) { return t.late && /past its ETA/.test(t.status); }).length;
        return "<tr><td><strong>" + esc(k.name) + "</strong></td><td class=num>" + fmt(k.onHand) + "</td><td class=num>" + fmt(k.openOrderDemand) +
          "</td><td class=num>" + fmt(k.ordersWaiting) + "</td><td>" + esc(day(k.firstShortDate)) + "</td>" +
          "<td>" + fmt(units) + " units on " + (k.inboundTrucks || []).length + " trucks" +
          (overdue ? ' <span class="tag red">' + overdue + " past ETA</span>" : "") + "</td></tr>";
      }).join("") + "</tbody>";
    // options per SKU: wait / reorder / rush (same HTML as demo/snapshot.py render_options)
    var names = { wait: "Wait", reorder: "Reorder", rush: "Rush" };
    var opts = skus.map(function (k) {
      var op = k.options || {}, lst = op.list || [];
      if (!lst.length) return "";
      var rec = lst.filter(function (x) { return x.kind === op.recommended; })[0] || {};
      var curve = op.curve || [], kinds = lst.map(function (x) { return x.kind; });
      var rows = lst.map(function (x) {
        var isRec = x.kind === op.recommended, sav = fmt(x.savable), be = x.breakEvenDelayDays, note = x.spendNote || "";
        return "<tr" + (isRec ? " class=rec" : "") + "><td><strong>" + esc(x.label) + "</strong>" + (isRec ? ' <span class="tag green">recommended</span>' : "") +
          '<div class="hint">' + esc(x.arrivesNote) + "</div></td><td>" + esc(day(x.arrives) || "on the road") + "</td>" +
          "<td class=num>" + money(x.extraSpendUsd) + (note && x.kind !== "wait" ? '<div class="hint">' + esc(note) + "</div>" : "") + "</td>" +
          "<td class=num>" + fmt(x.onTimeBestCase) + " of " + sav + "</td>" +
          "<td class=num>" + fmt(x.onTimeIfLate) + " of " + sav + '<div class="hint">' + money(x.lateValueIfLate) + " late</div></td>" +
          "<td>" + (x.kind === "wait" ? "&mdash;" : (be !== "" && be !== null && be !== undefined ? esc(fmt(be)) + "+ days" : "not within 21 days")) + "</td></tr>";
      }).join("");
      var differs = curve.some(function (pt) { return kinds.some(function (kd) { return pt[kd] !== pt[kinds[0]]; }); });
      var ctext = curve.length && differs
        ? "Orders on time as the late trucks slip 0 to " + (curve.length - 1) + " more days: " + kinds.map(function (kd) {
            return esc(names[kd] || kd) + " " + curve.map(function (pt) { return fmt(pt[kd]); }).join(" &middot; ");
          }).join(" | ")
        : "Every option keeps the same " + fmt(lst[0].onTimeIfLate) + " orders on time even if the late trucks slip " + (curve.length ? curve.length - 1 : 0) + " more days.";
      return '<div class="opt"><p class="opt-h"><strong>' + esc(k.name) + "</strong>: " + fmt(op.shortfallUnits) + " units short &middot; " +
        '<span class="tag green">Do: ' + esc(rec.label) + "</span></p>" +
        '<p class="defs">' + esc(op.why) + "</p>" +
        '<div class="table-wrap"><table class="tbl" aria-label="Options for ' + esc(k.name) + '"><thead><tr><th>Option</th><th>Stock here</th>' +
        "<th class=num>Extra spend</th><th class=num>On time, late trucks come tomorrow</th>" +
        "<th class=num>On time, they take " + fmt(op.whatIfDelayDays) + " more days</th><th>Beats waiting if they slip</th></tr></thead>" +
        "<tbody>" + rows + "</tbody></table></div>" +
        '<p class="hint curve">' + ctext + "</p></div>";
    }).join("");
    $("outOpts").innerHTML = opts;
    $("outOptH").hidden = !opts;
    // orders table
    $("outOrdersH").hidden = false;
    $("outOrders").innerHTML = "<thead><tr><th>Store</th><th>Committed ship</th><th class=num>Baskets</th><th class=num>Value</th>" +
      "<th>Short of</th><th>Waiting on</th></tr></thead><tbody>" +
      orders.map(function (o) {
        var parts = (o.shortParts || []).map(function (p) { return esc(p.name); }).join(", ");
        var w = (o.shortParts || [])[0] || {};
        var more = (o.shortParts || []).length > 1 ? " +" + ((o.shortParts || []).length - 1) : "";
        return "<tr><td>" + esc(o.store) + "</td><td>" + esc(day(o.committedShip)) +
          (o.overdue ? ' <span class="tag red">overdue</span>' : "") + "</td><td class=num>" + fmt(o.baskets) +
          "</td><td class=num>" + money(o.value) + "</td><td>" + parts + "</td>" +
          "<td>" + esc(w.truckStatus || "") + more + "</td></tr>";
      }).join("") + "</tbody>";
  }

  function renderRevenue(rows) {
    rows = rows.slice().sort(function (a, b) { return b.value - a.value; });
    hbars($("revChart"), rows.map(function (r) {
      return { label: r.label.replace(" Basket", ""), value: r.value, color: "var(--blue)", text: money(r.value) };
    }), { left: 190, aria: "Revenue by gift basket" });
  }

  function renderHumidity(h) {
    var hours = h.hours || [];
    var el = $("humChart");
    $("humHint").innerHTML = (h.mode === "demo" ? "<strong>Demo replay</strong> of real Dec 2020 weather &middot; " : "Live Open-Meteo &middot; ") +
      "dew point &rarr; est. RH at a " + esc(h.dockTempC) + "&deg;C dock &middot; SCO issue at " + esc(h.threshold) + "% for 3 h+";
    if (!hours.length) { el.innerHTML = '<p class="hint">No weather data yet. Press "Refresh weather".</p>'; return; }
    var W = 520, H = 190, L = 34, R = 8, T = 10, B = 28;
    var x = function (i) { return L + (W - L - R) * i / Math.max(1, hours.length - 1); };
    var y = function (v) { return T + (H - T - B) * (1 - v / 100); };
    var s = '<svg viewBox="0 0 ' + W + " " + H + '" role="img" aria-label="Estimated dock humidity by hour">';
    // bands
    s += '<rect x="' + L + '" y="' + y(100) + '" width="' + (W - L - R) + '" height="' + (y(h.severe) - y(100)) + '" fill="var(--red-bg)"/>';
    s += '<rect x="' + L + '" y="' + y(h.severe) + '" width="' + (W - L - R) + '" height="' + (y(h.threshold) - y(h.severe)) + '" fill="var(--amber-bg)"/>';
    [0, 25, 50, 75, 100].forEach(function (v) {
      s += '<line class="axis" x1="' + L + '" x2="' + (W - R) + '" y1="' + y(v) + '" y2="' + y(v) + '"/><text x="' + (L - 6) + '" y="' + (y(v) + 4) + '" text-anchor="end">' + v + "</text>";
    });
    // "now" marker = first forecast hour
    var nowIdx = hours.findIndex(function (p) { return p.forecast; });
    if (nowIdx > 0) {
      s += '<line x1="' + x(nowIdx) + '" x2="' + x(nowIdx) + '" y1="' + T + '" y2="' + (H - B) + '" stroke="var(--ink)" stroke-width="1"/>' +
        '<text x="' + (x(nowIdx) + 4) + '" y="' + (T + 10) + '" class="lbl">now</text>';
    }
    // day ticks
    hours.forEach(function (p, i) {
      if (p.t.slice(11, 13) === "00") s += '<text x="' + x(i) + '" y="' + (H - 10) + '" text-anchor="middle">' + esc(day(p.t)) + "</text>";
    });
    var path = function (key) { return hours.map(function (p, i) { return (i ? "L" : "M") + x(i).toFixed(1) + " " + y(p[key]).toFixed(1); }).join(" "); };
    s += '<path d="' + path("outdoorRH") + '" fill="none" stroke="var(--blue-soft)" stroke-width="1.5" stroke-dasharray="4 3"/>';
    s += '<path d="' + path("dockRH") + '" fill="none" stroke="var(--blue)" stroke-width="2.2"/>';
    s += '<text x="' + (W - R) + '" y="' + (H - 0) + '" text-anchor="end">\u2014 est. dock RH   - - outdoor RH</text>';
    el.innerHTML = s + "</svg>";
    $("humIssues").innerHTML = (h.openIssues || []).map(function (i) {
      return '<li><span class="tag ' + (i.severity >= 3 ? "red" : "amber") + '">SCO issue</span> ' + esc(i.description) + "</li>";
    }).join("") || '<li>No open humidity issues.</li>';
  }

  function renderStock(inv, m) {
    var t = inv.totals || {};
    $("stockHint").innerHTML = "Can't ship = expires before " + esc(day(m.shipCutoff)) + " (" + esc(m.minShelfLifeDays) + " days) &middot; " +
      esc(fmt(t.expired)) + " expired, " + esc(fmt(t.tooSoon)) + " too close to ship (" + esc(money(t.expiredValue + t.tooSoonValue)) + ")";
    var items = (inv.items || []).slice().sort(function (a, b) {
      return (b.belowMin - a.belowMin) || ((b.expired + b.tooSoon) - (a.expired + a.tooSoon));
    });
    var maxU = Math.max.apply(null, items.map(function (r) { return r.shippable + r.tooSoon + r.expired; }).concat([1]));
    var w = function (v) { return Math.round(120 * v / maxU); };
    $("stockTable").innerHTML = "<thead><tr><th>Item</th><th class=num>Shippable</th><th class=num>Min</th><th class=num>Too close</th><th class=num>Expired</th><th>Mix</th><th class=num>Value at risk</th><th>Inbound (in transit)</th></tr></thead><tbody>" +
      items.map(function (r) {
        return '<tr class="' + (r.belowMin ? "warn" : "") + '"><td>' + esc(r.name) + (r.belowMin ? ' <span class="tag red">below min</span>' : "") + "</td>" +
          "<td class=num>" + esc(fmt(r.shippable)) + "</td><td class=num>" + esc(fmt(r.minStock)) + "</td>" +
          "<td class=num>" + esc(fmt(r.tooSoon)) + "</td><td class=num>" + esc(fmt(r.expired)) + "</td>" +
          '<td><span class="bar-mini" style="width:' + w(r.shippable) + 'px;background:var(--green)"></span><span class="bar-mini" style="width:' + w(r.tooSoon) + 'px;background:var(--amber)"></span><span class="bar-mini" style="width:' + w(r.expired) + 'px;background:var(--red)"></span></td>' +
          "<td class=num>" + esc(money(r.valueAtRisk)) + "</td>" +
          "<td>" + (r.inboundInTransit ? esc(fmt(r.inboundInTransit)) + " &middot; ETA " + esc(day(r.inboundNextEta)) : '<span class="hint">none</span>') + "</td></tr>";
      }).join("") + "</tbody>";
  }

  function renderOrders(lo) {
    $("ordSummary").innerHTML = (lo.byStatus || []).map(function (r) {
      return '<span class="tag ' + (r.label.indexOf("not shipped") > 0 ? "red" : "amber") + '">' + esc(r.label) + ": " + esc(fmt(r.value)) + "</span>";
    }).join("") + (lo.overdueValue ? ' <span class="hint">' + esc(money(lo.overdueValue)) + " not shipped yet</span>" : "");
    $("ordTable").innerHTML = "<thead><tr><th>Store</th><th>Status</th><th>Promised ship</th><th class=num>Days overdue</th><th>Promised delivery</th><th class=num>Value</th><th>Order</th></tr></thead><tbody>" +
      (lo.overdue || []).map(function (o) {
        return "<tr><td>" + esc(o.store) + "</td><td>" + esc(o.status) + "</td><td>" + esc(day(o.committedShip)) + "</td><td class=num>" + esc(o.daysOverdue) +
          "</td><td>" + esc(day(o.committedDelivery)) + "</td><td class=num>" + esc(money(o.value)) + '</td><td><code title="' + esc(o.order) + '">' + esc(o.order.slice(0, 8)) + "</code></td></tr>";
      }).join("") + "</tbody>";
  }

  function fillFefoItems(items) {
    var sel = $("fefoItem");
    if (sel.options.length) return;
    sel.innerHTML = items.map(function (r) { return '<option value="' + esc(r.item) + '">' + esc(r.item + " \u00b7 " + r.name) + "</option>"; }).join("");
    var cookie = items.filter(function (r) { return r.item === "PART003"; })[0];
    if (cookie) sel.value = "PART003";
    fefo(sel.value);
  }

  function fefo(item) {
    if (!item) return;
    var out = $("fefoOut");
    out.textContent = "Looking up\u2026";
    api("/lots/next/" + encodeURIComponent(item)).then(function (r) {
      var b = r.body;
      if (r.status !== 200) {
        out.innerHTML = '<div class="lotcard err"><div class="big">' + esc(b.error.code) + '</div><div>' + esc(b.error.message) + "</div></div>";
        return;
      }
      var l = b.lot, sk = b.skipped;
      out.innerHTML = '<div class="lotcard"><div class="muted">Pack from lot</div><div class="big"><code>' + esc(l.lotId) + "</code></div>" +
        "<div>" + esc(fmt(l.quantity)) + " " + esc(l.uom) + " &middot; expires <strong>" + esc(day(l.expirationDate)) + "</strong> (" + esc(l.daysToExpiry) + " days left)</div>" +
        '<div class="muted">Skipped: ' + esc(sk.expired.lots) + " expired lot(s), " + esc(sk.tooSoon.lots) + " lot(s) expiring before " + esc(day(b.shipCutoff)) + " (" + esc(fmt(sk.tooSoon.quantity)) + " units).</div>" +
        (b.nextLots.length ? '<div class="muted">Then: ' + b.nextLots.map(function (n) { return esc(day(n.expirationDate)) + " (" + esc(fmt(n.quantity)) + ")"; }).join(", ") + "</div>" : "") + "</div>";
    }).catch(function () { out.textContent = "Lookup failed."; });
  }
  $("fefoForm").addEventListener("submit", function (ev) { ev.preventDefault(); fefo($("fefoItem").value); });
  $("fefoItem").addEventListener("change", function () { fefo($("fefoItem").value); });

  if (auth) { load(); } else { showLogin(""); }
})();
