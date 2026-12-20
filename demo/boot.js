/* Online demo only (served by the demo gate, not part of the app): the gate signs every API call in as the
   limited user "demo", so the dashboard skips its sign-in form. A banner says what this is. */
(function () {
  "use strict";
  try { sessionStorage.setItem("crunchcoAuth", "online-demo"); } catch (e) { /* private mode: login form shows */ }
  document.addEventListener("DOMContentLoaded", function () {
    var out = document.getElementById("logout");
    if (out) { out.hidden = true; }
    if (document.getElementById("demoBanner")) { return; }  // the gate already rendered the banner (demo/snapshot.py)
    var b = document.createElement("div");
    b.setAttribute("role", "note");
    b.style.cssText = "background:#fff4d6;color:#3d2c00;border-bottom:1px solid #e8c766;padding:8px 14px;font:14px/1.4 system-ui,sans-serif;text-align:center";
    b.textContent = "Live online demo of Warehouse Monday on InterSystems Supply Chain Orchestrator. Shared sandbox: " +
      "you are signed in as a limited demo user, write-backs (draft PO, close issue) are real SCO writes, and the data resets every 6 hours.";
    document.body.insertBefore(b, document.body.firstChild);
  });
})();
