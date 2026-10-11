/// The page, the script and the stylesheet of the trace explorer of `cadence dev`.
///
/// The runner of `cadence dev` serves these files at `/_cadence`. The script reads the JSON routes of
/// `devToolRoutes` under `/_cadence/api`. It writes each value as text, never as HTML, so a value of a trace cannot
/// run as a script.
library;

/// The HTML page of the explorer. The same page shows the request list at `/_cadence` and one trace at
/// `/_cadence/traces/<requestId>`.
const explorerHtml = r'''<!DOCTYPE html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>cadence explorer</title>
<link rel="stylesheet" href="/_cadence/explorer.css">
</head>
<body>
<header><a href="/_cadence">cadence explorer</a></header>
<main id="main"><p>Loading…</p></main>
<script src="/_cadence/explorer.js"></script>
</body>
</html>
''';

/// The stylesheet of the explorer.
const explorerStyle = r'''body { font: 14px/1.4 system-ui, sans-serif; margin: 0; color: #1d2330; background: #f6f7f9; }
header { padding: 10px 16px; background: #1d2330; }
header a { color: #fff; font-weight: 600; text-decoration: none; }
main { padding: 16px; }
table { border-collapse: collapse; width: 100%; background: #fff; }
th, td { text-align: left; padding: 6px 10px; border-bottom: 1px solid #e3e6eb; vertical-align: top; }
th { font-weight: 600; color: #5a6272; }
tr.row:hover { background: #eef2f8; cursor: pointer; }
.status { font-weight: 600; }
.s2 { color: #1f7a3d; } .s3 { color: #2b5fb4; } .s4 { color: #b06b00; } .s5 { color: #b3261e; }
.why { background: #fff; border-left: 4px solid #2b5fb4; padding: 10px 14px; margin-bottom: 16px; }
.why.s4 { border-color: #b06b00; } .why.s5 { border-color: #b3261e; }
section { background: #fff; margin-bottom: 16px; padding: 10px 14px; }
h2 { font-size: 15px; margin: 0 0 8px; }
code { font: 12px/1.4 ui-monospace, monospace; }
.terminal { font-weight: 600; }
.bar { background: #2b5fb4; height: 8px; min-width: 2px; }
.muted { color: #5a6272; }
''';

/// The script of the explorer.
const explorerScript = r'''"use strict";
(function () {
  const main = document.getElementById("main");

  function el(tag, text, cls) {
    const node = document.createElement(tag);
    if (text !== undefined && text !== null) node.textContent = String(text);
    if (cls) node.className = cls;
    return node;
  }

  function statusClass(status) { return "s" + String(status).charAt(0); }

  function ms(micros) { return micros === undefined ? "" : (micros / 1000).toFixed(1) + " ms"; }

  function table(headings, rows) {
    const t = el("table");
    const head = el("tr");
    headings.forEach(function (h) { head.appendChild(el("th", h)); });
    t.appendChild(head);
    rows.forEach(function (r) { t.appendChild(r); });
    return t;
  }

  function show(nodes) {
    main.replaceChildren.apply(main, nodes);
  }

  async function getJson(path) {
    const response = await fetch(path, { headers: { accept: "application/json" } });
    if (!response.ok) throw new Error(path + " gave " + response.status);
    return response.json();
  }

  async function list() {
    document.title = "Requests · cadence explorer";
    const data = await getJson("/_cadence/api/requests?limit=200");
    const rows = data.requests.map(function (r) {
      const row = el("tr", null, "row");
      row.appendChild(el("td", new Date(r.startedAt).toLocaleTimeString()));
      row.appendChild(el("td", r.endpoint || "—"));
      row.appendChild(el("td", r.routeTemplate || ""));
      row.appendChild(el("td", r.status, "status " + statusClass(r.status)));
      row.appendChild(el("td", ms(r.duration)));
      row.appendChild(el("td", r.terminalNode));
      row.appendChild(el("td", r.requestId, "muted"));
      row.addEventListener("click", function () {
        location.href = "/_cadence/traces/" + encodeURIComponent(r.requestId);
      });
      return row;
    });
    if (rows.length === 0) {
      show([el("p", "No requests yet. Send a request to the app, then reload this page.")]);
      return;
    }
    show([table(["Time", "Endpoint", "Route", "Status", "Duration", "Terminal node", "Request id"], rows)]);
  }

  function issuesOf(trace) {
    const found = [];
    trace.steps.forEach(function (step) {
      (step.issues || []).forEach(function (issue) { found.push({ step: step, issue: issue }); });
    });
    return found;
  }

  function why(trace, issues) {
    const box = el("div", null, "why " + statusClass(trace.status));
    const title = el("p");
    title.appendChild(el("strong", trace.status + " at " + trace.terminalNode));
    title.appendChild(el("span", " · " + (trace.endpoint || "no route") + " · " + ms(trace.duration)));
    box.appendChild(title);
    const atEnd = issues.filter(function (found) { return found.step.node === trace.terminalNode; });
    atEnd.forEach(function (found) {
      const issue = found.issue;
      box.appendChild(el("p", issue.code + (issue.pointer ? " at " + issue.pointer : "") +
        (issue.message ? ": " + issue.message : "")));
    });
    const work = trace.steps.filter(function (step) { return step.type === "work"; });
    if (work.length > 0) {
      box.appendChild(el("p", "Unit of work: " + work.map(function (step) { return step.kind; }).join(", ") + ".",
        "muted"));
    }
    return box;
  }

  function section(title, content) {
    const s = el("section");
    s.appendChild(el("h2", title));
    s.appendChild(content);
    return s;
  }

  function pathPanel(trace) {
    const rows = trace.steps.filter(function (step) { return step.type === "node"; }).map(function (step) {
      const row = el("tr");
      row.appendChild(el("td", step.phase, "muted"));
      row.appendChild(el("td", step.node, step.node === trace.terminalNode ? "terminal" : null));
      row.appendChild(el("td", step.answer));
      row.appendChild(el("td", ms(step.took)));
      return row;
    });
    return section("Path", table(["Phase", "Node", "Answer", "Took"], rows));
  }

  function issuesPanel(issues) {
    if (issues.length === 0) return section("Issues", el("p", "No issues.", "muted"));
    const rows = issues.map(function (found) {
      const issue = found.issue;
      const row = el("tr");
      row.appendChild(el("td", issue.code));
      row.appendChild(el("td", issue.pointer || "", null));
      row.appendChild(el("td", issue.message || ""));
      row.appendChild(el("td", found.step.node || found.step.type, "muted"));
      return row;
    });
    return section("Issues", table(["Code", "Pointer", "Message", "Step"], rows));
  }

  function settlementPanel(trace) {
    const rows = trace.steps.filter(function (step) {
      return step.type === "work" || step.type === "interceptor" || step.type === "safety_net" || step.type === "note";
    }).map(function (step) {
      const row = el("tr");
      row.appendChild(el("td", step.type));
      const text = step.type === "work" ? step.kind + (step.workId ? " " + step.workId : "")
        : step.type === "interceptor" ? step.name + (step.calledNext ? "" : " (stopped the request)")
        : step.type === "safety_net" ? step.errorType
        : step.key + " = " + JSON.stringify(step.value);
      row.appendChild(el("td", text));
      return row;
    });
    if (rows.length === 0) return section("Settlement", el("p", "No unit of work, interceptor or note.", "muted"));
    return section("Settlement", table(["Step", "Detail"], rows));
  }

  function timelinePanel(trace) {
    const total = Math.max(trace.duration || 1, 1);
    const rows = trace.steps.map(function (step) {
      const row = el("tr");
      row.appendChild(el("td", ms(step.at), "muted"));
      row.appendChild(el("td", step.node || step.name || step.kind || step.key || step.type));
      const cell = el("td");
      const bar = el("div", null, "bar");
      bar.style.marginLeft = (100 * (step.at || 0) / total).toFixed(2) + "%";
      bar.style.width = (100 * (step.took || 0) / total).toFixed(2) + "%";
      cell.appendChild(bar);
      row.appendChild(cell);
      return row;
    });
    return section("Timeline", table(["At", "Step", ""], rows));
  }

  async function trace(requestId) {
    document.title = requestId + " · cadence explorer";
    const data = await getJson("/_cadence/api/traces/" + encodeURIComponent(requestId));
    const issues = issuesOf(data);
    const nodes = [why(data, issues), pathPanel(data), issuesPanel(issues), settlementPanel(data), timelinePanel(data)];
    if (data.droppedSteps) nodes.push(el("p", data.droppedSteps + " steps were dropped.", "muted"));
    show(nodes);
  }

  const match = location.pathname.match(/^\/_cadence\/traces\/(.+)$/);
  (match ? trace(decodeURIComponent(match[1])) : list()).catch(function (error) {
    show([el("p", String(error))]);
  });
})();
''';
