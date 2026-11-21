/// The page, the script and the stylesheet of the trace explorer of `cadence dev`.
///
/// The runner of `cadence dev` serves these files at `/_cadence`. The script reads the JSON routes of
/// `devToolRoutes` under `/_cadence/api`. It writes each value as text, never as HTML, so a value of a trace cannot
/// run as a script.
library;

/// Gives the [asset] with the paths of the explorer at `/_<namespace>` in place of `/_cadence`.
///
/// Give [explorerHtml] or [explorerScript]. If [namespace] is `cadence`, the result is [asset].
String explorerAssetIn(String asset, String namespace) =>
    namespace == 'cadence' ? asset : asset.replaceAll('/_cadence', '/_$namespace');

/// The HTML page of the explorer. The same page shows each view:
///
/// - `/_cadence`: the request list.
/// - `/_cadence/traces/<requestId>`: one trace.
/// - `/_cadence/routes`, `/_cadence/contracts`, `/_cadence/jobs`, `/_cadence/outbox` and `/_cadence/explain`.
const explorerHtml = r'''<!DOCTYPE html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>cadence explorer</title>
<link rel="stylesheet" href="/_cadence/explorer.css">
</head>
<body>
<header><a class="home" href="/_cadence">cadence explorer</a>
<nav><a href="/_cadence">Requests</a><a href="/_cadence/routes">Routes</a><a href="/_cadence/contracts">Contracts</a>
<a href="/_cadence/jobs">Jobs</a><a href="/_cadence/outbox">Outbox</a><a href="/_cadence/explain">Explain</a></nav>
</header>
<main id="main"><p>Loading…</p></main>
<script src="/_cadence/explorer.js"></script>
</body>
</html>
''';

/// The stylesheet of the explorer.
const explorerStyle = r'''body { font: 14px/1.4 system-ui, sans-serif; margin: 0; color: #1d2330; background: #f6f7f9; }
header { padding: 10px 16px; background: #1d2330; display: flex; gap: 24px; align-items: baseline; }
header a { color: #c9d1e0; text-decoration: none; margin-right: 14px; }
header a.home { color: #fff; font-weight: 600; }
header a:hover { color: #fff; }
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
details { background: #fff; margin-bottom: 6px; padding: 6px 10px; }
summary { cursor: pointer; }
pre { font: 12px/1.4 ui-monospace, monospace; overflow-x: auto; }
button { font: inherit; padding: 2px 10px; cursor: pointer; }
form { background: #fff; padding: 10px 14px; margin-bottom: 16px; display: grid; gap: 8px; max-width: 720px; }
input, select, textarea { font: 12px/1.4 ui-monospace, monospace; padding: 4px; }
textarea { min-height: 70px; }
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
      return step.type === "work" || step.type === "interceptor" || step.type === "safety_net" || step.type === "note"
        || step.type === "outbound";
    }).map(function (step) {
      const row = el("tr");
      row.appendChild(el("td", step.type));
      const text = step.type === "work" ? step.kind + (step.workId ? " " + step.workId : "")
        : step.type === "interceptor" ? step.name + (step.calledNext ? "" : " (stopped the request)")
        : step.type === "safety_net" ? step.errorType
        : step.type === "outbound" ? step.service + " " + step.method + " " + step.route + " "
          + (step.status || "no status") + " " + ms(step.took)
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
      const label = step.type === "outbound" ? step.service + " " + step.method + " " + step.route : null;
      row.appendChild(el("td", label || step.node || step.name || step.kind || step.key || step.type));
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

  function tracePanels(data) {
    const issues = issuesOf(data);
    const nodes = [why(data, issues), pathPanel(data), issuesPanel(issues), settlementPanel(data), timelinePanel(data)];
    if (data.droppedSteps) nodes.push(el("p", data.droppedSteps + " steps were dropped.", "muted"));
    return nodes;
  }

  async function trace(requestId) {
    document.title = requestId + " · cadence explorer";
    show(tracePanels(await getJson("/_cadence/api/traces/" + encodeURIComponent(requestId))));
  }

  function field(form, label, input) {
    const wrapper = el("label", label);
    wrapper.appendChild(el("br"));
    wrapper.appendChild(input);
    form.appendChild(wrapper);
    return input;
  }

  function explain() {
    document.title = "Explain · cadence explorer";
    const form = el("form");
    const method = field(form, "Method", el("select"));
    ["GET", "POST", "PUT", "PATCH", "DELETE", "HEAD"].forEach(function (name) { method.appendChild(el("option", name)); });
    const target = field(form, "Path and query", el("input"));
    target.value = "/";
    const headers = field(form, "Headers, one on each line as name: value", el("textarea"));
    const body = field(form, "Body", el("textarea"));
    form.appendChild(el("button", "Explain"));
    const result = el("div");
    form.addEventListener("submit", function (event) {
      event.preventDefault();
      const lines = headers.value.split("\n").map(function (line) { return line.trim(); }).filter(Boolean);
      const list = lines.map(function (line) {
        const colon = line.indexOf(":");
        return { name: line.slice(0, colon).trim(), value: line.slice(colon + 1).trim() };
      }).filter(function (header) { return header.name.length > 0; });
      if (body.value && !list.some(function (h) { return h.name.toLowerCase() === "content-type"; })) {
        list.push({ name: "content-type", value: "application/json" });
      }
      const request = { method: method.value, target: target.value, headers: list };
      if (body.value) request.body = body.value;
      fetch("/_cadence/api/explain", {
        method: "POST",
        headers: { "content-type": "application/json", accept: "application/json" },
        body: JSON.stringify(request),
      }).then(function (response) {
        if (!response.ok) throw new Error("The dry run gave " + response.status);
        return response.json();
      }).then(function (data) {
        const reached = data.trace.terminalNode === "handle" && data.status === 204;
        const nodes = [el("p", reached
          ? "The request gets to the handler. The dry run did not call the handler, and the work rolled back."
          : "A step stops the request before the handler.")];
        result.replaceChildren.apply(result, nodes.concat(tracePanels(data.trace)));
      }).catch(function (error) { result.replaceChildren(el("p", String(error))); });
    });
    show([section("Explain: a dry run", form), result]);
    return Promise.resolve();
  }

  function cells(row, values) {
    values.forEach(function (value) { row.appendChild(el("td", value === undefined || value === null ? "" : value)); });
    return row;
  }

  function issueCodes(issues) { return (issues || []).join(", "); }

  function time(iso) { return iso ? new Date(iso).toLocaleTimeString() : ""; }

  async function routes() {
    document.title = "Routes · cadence explorer";
    const data = await getJson("/_cadence/api/routes");
    const rows = data.routes.map(function (r) {
      return cells(el("tr"), [r.method, r.path, r.endpoint, r.authentication, (r.scopes || []).join(" "),
        r.idempotency + (r.idempotencyReason ? ": " + r.idempotencyReason : ""), r.work || ""]);
    });
    show([section("Routes", table(["Method", "Path", "Endpoint", "Authentication", "Scopes", "Idempotency", "Work"],
      rows))]);
  }

  async function contracts() {
    document.title = "Contracts · cadence explorer";
    const data = await getJson("/_cadence/api/contracts");
    const nodes = Object.keys(data).map(function (name) {
      const entry = data[name];
      const details = el("details");
      details.appendChild(el("summary", entry.method ? name + " · " + entry.method + " " + entry.path : name));
      details.appendChild(el("pre", JSON.stringify(entry, null, 2)));
      return details;
    });
    show([el("h2", "Contracts")].concat(nodes.length > 0 ? nodes : [el("p", "No contracts.", "muted")]));
  }

  async function runNow(name, button) {
    button.disabled = true;
    const response = await fetch("/_cadence/api/jobs/" + encodeURIComponent(name) + "/run", { method: "POST" });
    if (!response.ok) throw new Error("The run of " + name + " gave " + response.status);
    await jobs();
  }

  async function jobs() {
    document.title = "Jobs · cadence explorer";
    const data = await getJson("/_cadence/api/jobs");
    const registry = data.jobs.map(function (job) {
      const row = cells(el("tr"), [job.name, job.queue, job.schedule || "", time(job.next), job.maxAttempts,
        ms(job.timeout)]);
      const cell = el("td");
      if (job.schedule) {
        const button = el("button", "Run now");
        button.addEventListener("click", function () {
          runNow(job.name, button).catch(function (error) { show([el("p", String(error))]); });
        });
        cell.appendChild(button);
      }
      row.appendChild(cell);
      return row;
    });
    const runs = data.runs.map(function (run) {
      return cells(el("tr"), [time(run.changedAt), run.name, run.state, run.attempt, issueCodes(run.issues),
        run.note, run.requestId, run.jobId]);
    });
    show([
      section("Jobs", registry.length > 0
        ? table(["Name", "Queue", "Schedule", "Next slot", "Max attempts", "Timeout", ""], registry)
        : el("p", "The app has no jobs.", "muted")),
      section("Runs", runs.length > 0
        ? table(["Changed", "Name", "State", "Attempt", "Issues", "Note", "Request id", "Job id"], runs)
        : el("p", "The workers did not change a job yet.", "muted")),
    ]);
  }

  async function outbox() {
    document.title = "Outbox · cadence explorer";
    const data = await getJson("/_cadence/api/outbox");
    const rows = data.entries.map(function (entry) {
      const row = cells(el("tr"), [time(entry.changedAt), entry.type, entry.state, entry.attempt,
        issueCodes(entry.issues), entry.endpoint]);
      const cell = el("td");
      if (entry.requestId) {
        const link = el("a", entry.requestId);
        link.href = "/_cadence/traces/" + encodeURIComponent(entry.requestId);
        cell.appendChild(link);
      }
      row.appendChild(cell);
      row.appendChild(el("td", entry.effectId, "muted"));
      return row;
    });
    show([section("Outbox", rows.length > 0
      ? table(["Changed", "Type", "State", "Attempt", "Issues", "Endpoint", "Request id", "Effect id"], rows)
      : el("p", "The relay did not change an entry yet. An entry shows here when the relay claims it.", "muted"))]);
  }

  const views = { "/_cadence/routes": routes, "/_cadence/contracts": contracts, "/_cadence/jobs": jobs,
    "/_cadence/outbox": outbox, "/_cadence/explain": explain };
  const path = location.pathname.replace(/\/$/, "");
  const match = path.match(/^\/_cadence\/traces\/(.+)$/);
  (match ? trace(decodeURIComponent(match[1])) : (views[path] || list)()).catch(function (error) {
    show([el("p", String(error))]);
  });
})();
''';
