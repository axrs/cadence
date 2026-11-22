/// The samples of the guide to overload protection: a slow report, a cheap read, and a process that sheds load.
library;

import 'dart:convert';

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';

/// Makes the CSV of the report of the [month] for the [tenant]. It is slow: it reads many rows of the database.
typedef BuildReport = Future<String> Function(String tenant, String month);

/// The dependencies of the sample.
final class ReportDeps {
  /// Makes the dependencies with the function that makes a report.
  const ReportDeps(this.buildReport);

  /// Makes the CSV of one report.
  final BuildReport buildReport;
}

Checked<String> _readMonth(RequestReader r) {
  final month = r.path('month', const TextRule(minLength: 7, maxLength: 7));
  return r.build(() => month.value);
}

Checked<String> _readSku(RequestReader r) {
  final sku = r.path('sku', const TextRule(maxLength: 40));
  return r.build(() => sku.value);
}

Checked<void> _readNothing(RequestReader r) => r.build(() {});

// #docregion report
/// `GET /reports/:month`. The report reads many rows, so the endpoint limits the requests in flight:
///
/// - At most 4 reports run at the same time in each process. Two more wait for a maximum of 2 seconds. Each other
///   request gets `503` with `Retry-After: 2`.
/// - One tenant runs one report at a time. A second report of the same tenant gets `429` with `Retry-After: 1`.
const runReport = Endpoint<String>.get(
  '/reports/:month',
  name: 'RunReport',
  incoming: RequestContract(name: 'IncomingRunReport', read: _readMonth),
  authentication: .required,
  responses: {200: ResponseSpec.empty()},
  rateLimits: [
    RateLimit.concurrent(4, name: 'reports', queue: 2, wait: Duration(seconds: 2)),
    RateLimit.concurrent(1, name: 'reports-per-tenant', by: .tenant),
  ],
);
// #enddocregion report

/// `GET /prices/:sku`. A cheap read with no limit. It still answers while the reports are full.
const getPrice = Endpoint<String>.get(
  '/prices/:sku',
  name: 'GetPrice',
  incoming: RequestContract(name: 'IncomingGetPrice', read: _readSku),
  authentication: .required,
  responses: {200: ResponseSpec.empty()},
);

// #docregion ready
/// `GET /ready`. The readiness check of the load balancer. `neverShed` keeps it out of `RequestLimits.inFlight`, so
/// a full process still answers it, and the load balancer does not remove the instance.
const ready = Endpoint<void>.get(
  '/ready',
  name: 'Ready',
  incoming: RequestContract(name: 'IncomingReady', read: _readNothing),
  authentication: .none,
  responses: {204: ResponseSpec.empty()},
);

/// The routes of the sample. The readiness route has `neverShed: true`.
const List<Route<Object?, ReportDeps>> reportRoutes = [
  Route<String, ReportDeps>.of(runReport, _reportHandler),
  Route<String, ReportDeps>.handle(getPrice, _getPrice),
  Route<void, ReportDeps>.handle(ready, _ready, neverShed: true),
];
// #enddocregion ready

// #docregion limits
/// The limits of the process: at most 64 requests in flight. Each other request gets `503` with `Retry-After: 1`
/// before any work begins. Choose the number from a load test of one process.
const processLimits = RequestLimits.standard(inFlight: 64);
// #enddocregion limits

/// The handler of `GET /reports/:month`: makes the CSV of the report for the tenant of the caller.
final class RunReportHandler extends ActionHandler<String> {
  /// Makes the handler with the function that makes a report.
  const RunReportHandler(this.buildReport);

  /// Makes the CSV of one report.
  final BuildReport buildReport;

  @override
  Future<Reply> handle(String incoming, RequestContext ctx) async {
    final csv = await buildReport(ctx.identity?.tenant ?? 'none', incoming);
    return Reply.ok(RawPayload(EncodedBody.bytes(utf8.encode(csv), contentType: 'text/csv')));
  }
}

Future<Reply> _getPrice(String sku, RequestContext ctx, ReportDeps deps) async => Reply.ok(
  RawPayload(EncodedBody.bytes(utf8.encode('{"sku":"$sku","cents":1250}'), contentType: 'application/json')),
);

RunReportHandler _reportHandler(ReportDeps deps) => RunReportHandler(deps.buildReport);

Future<Reply> _ready(void incoming, RequestContext ctx, ReportDeps deps) async => const Reply.noContent();
