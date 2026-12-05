/// The dev-only `/_cadence` routes that give the data of the trace explorer.
library;

import 'dart:convert';

import 'package:cadence_contract/cadence_contract.dart';

import '../app/app.dart';
import '../app/route_listing.dart';
import '../auth/authenticator.dart';
import '../handler/api_handler.dart';
import '../handler/lookup.dart';
import '../handler/request_context.dart';
import '../http/encoded_body.dart';
import '../http/headers.dart';
import '../http/raw_request.dart';
import '../http/request_body.dart';
import '../http/request_id.dart';
import '../openapi/contract_snapshot.dart';
import '../reply/payload.dart';
import '../reply/reply.dart';
import '../route/route.dart';
import '../telemetry/redaction.dart';
import 'dev_activity.dart';
import 'trace_store.dart';

part 'dev_tool_handlers.dart';
part 'dev_tool_reads.dart';

/// Gives the dev-only routes of the trace explorer. Add them to the routes of the app on a computer of a developer.
///
/// ```dart
/// final routes = [...shopRoutes, ...devToolRoutes(shopRoutes, traces: store)];
/// ```
///
/// Each route gives JSON:
///
/// - `GET <path>/api/requests?limit=`: the newest kept traces, as short summaries. The default limit is 50.
/// - `GET <path>/api/traces/:requestId`: one kept trace, as `StoredTrace.data`. A trace that the store does not
///   have gives `404`.
/// - `GET <path>/api/routes`: the routes of the app, as `cadence routes` shows them.
/// - `GET <path>/api/contracts`: the contract snapshot of the API version of the request.
///
/// If you give an [explain] function, there is one more route:
///
/// - `POST <path>/api/explain`: a dry run of the request in the body. The body has `method`, `target` (the path and
///   the query), an optional `headers` list of `name` and `value` objects, and an optional `body` text. The response
///   has the `status` of the dry run and its `trace`, as `StoredTrace.data` after the [redaction].
///
/// Give `app.explain` of the app as [explain]. If the routes are in the same app, give a function that calls the
/// app after `App.build`.
///
/// If you give an [activity], there are three more routes:
///
/// - `GET <path>/api/jobs`: the jobs of the observed runner, and the recorded jobs.
/// - `POST <path>/api/jobs/:name/run`: runs one attempt of the scheduled job `name` now. An unknown job gives `404`.
/// - `GET <path>/api/outbox`: the recorded outbox entries.
///
/// Each route is hidden and dev-only. `App.build` fails if the app has a dev-only route and the environment is
/// production, so the app never gives traces to a caller in production. The routes need no credential, but they
/// accept only a request from this computer. A request from a client address that is not loopback, with another
/// `Host`, an `Origin` of another site, or `Sec-Fetch-Site: cross-site` gets `403`. Thus a page of another site cannot read the traces or run a job, also
/// with DNS rebinding.
///
/// Give the [namespace] of `App.build`. The codes in the contract snapshot are in the namespace, and the default
/// [path] is `/_<namespace>`, for example `/_cadence`.
List<Route<Object?, D>> devToolRoutes<D>(
  Iterable<Route<Object?, D>> routes, {
  required TraceStore traces,
  DevActivity? activity,
  Future<Handled> Function(RawRequest request)? explain,
  Redaction redaction = const Redaction.standard(),
  String namespace = Problem.defaultNamespace,
  String? path,
}) {
  final base = path ?? '/_$namespace';
  // The codes of the traces are in the namespace of the app, as a client sees them.
  final redacted = redaction.namespace == Problem.defaultNamespace ? redaction.withNamespace(namespace) : redaction;
  final listed = List<Route<Object?, D>>.unmodifiable(routes);
  return [
    for (final (endpoint, handler) in [
      ..._traceRoutes(base, traces),
      ..._appRoutes(base, listed, namespace),
      if (explain != null) _explainRoute(base, explain, redacted),
      if (activity != null) ..._activityRoutes(base, activity),
    ])
      Route<Object?, D>.of(endpoint, (_) => handler, hidden: true, devOnly: true, authenticator: _LocalOnly<D>()),
  ];
}

/// An endpoint of the dev tools and its handler.
typedef _DevRoute = (Endpoint<Object?>, ApiHandler<Object?>);

/// Gives the `GET` endpoint [name] of the dev tools at [path], with an empty `200` and optional authentication.
Endpoint<Object?> _devGet(
  String path,
  RequestContract<Object?> incoming, {
  required String name,
  required String description,
  Set<IssueInfo> issues = const {},
}) => Endpoint.get(
  path,
  name: name,
  incoming: incoming,
  responses: const {200: ResponseSpec.empty()},
  authentication: .optional,
  issues: issues,
  description: description,
);

/// Gives the routes that read the kept [traces]: the summaries and one trace.
List<_DevRoute> _traceRoutes(String base, TraceStore traces) => [
  (
    _devGet(
      '$base/api/requests',
      const RequestContract(name: 'IncomingDevRequests', read: _readLimit),
      name: devRequestsEndpoint,
      description: 'The newest kept traces, as summaries. Dev-only.',
    ),
    _RequestsHandler(traces),
  ),
  (
    _devGet(
      '$base/api/traces/:requestId',
      const RequestContract(name: 'IncomingDevTrace', read: _readRequestId),
      name: devTraceEndpoint,
      issues: {NotFound.info},
      description: 'One kept trace. Dev-only.',
    ),
    _TraceHandler(traces),
  ),
];

/// Gives the routes that describe the app: the [listed] routes and the contract snapshot in the [namespace].
List<_DevRoute> _appRoutes<D>(String base, List<Route<Object?, D>> listed, String namespace) => [
  _routesRoute(base, listed),
  _contractsRoute(base, listed, namespace),
];

/// Gives the route that lists the [listed] routes.
_DevRoute _routesRoute<D>(String base, List<Route<Object?, D>> listed) => (
  _devGet(
    '$base/api/routes',
    const RequestContract(name: 'IncomingDevRoutes', read: _readNothing),
    name: devRoutesEndpoint,
    description: 'The routes of the app. Dev-only.',
  ),
  _DataHandler(
    (_) => {
      'routes': [for (final route in listed) RouteEntry.of(route.endpoint).toData()],
    },
  ),
);

/// Gives the route of the contract snapshot of the [listed] routes, with the codes in the [namespace].
_DevRoute _contractsRoute<D>(String base, List<Route<Object?, D>> listed, String namespace) => (
  _devGet(
    '$base/api/contracts',
    const RequestContract(name: 'IncomingDevContracts', read: _readNothing),
    name: devContractsEndpoint,
    description: 'The contract snapshot of the API version of the request. Dev-only.',
  ),
  _DataHandler((ctx) => contractSnapshotData(listed, version: ctx.version, namespace: namespace)),
);

/// Gives the route of a dry run with [explain]. The trace of the dry run uses the [redacted] codes.
_DevRoute _explainRoute(String base, Future<Handled> Function(RawRequest request) explain, Redaction redacted) => (
  Endpoint.post(
    '$base/api/explain',
    name: devExplainEndpoint,
    incoming: const RequestContract(name: 'IncomingDevExplain', read: _readExplain, body: .required),
    responses: const {200: ResponseSpec.empty()},
    authentication: .optional,
    idempotency: const Idempotency.notApplicable(reason: 'a dry run changes no data'),
    description: 'A dry run of a request. Dev-only.',
  ),
  _ExplainHandler(explain, redacted),
);

/// Gives the routes that show the [activity] of the jobs and the outbox, and run a job.
List<_DevRoute> _activityRoutes(String base, DevActivity activity) => [
  _jobsRoute(base, activity),
  _runJobRoute(base, activity),
  _outboxRoute(base, activity),
];

/// Gives the route that lists the jobs and the runs of the [activity].
_DevRoute _jobsRoute(String base, DevActivity activity) => (
  _devGet(
    '$base/api/jobs',
    const RequestContract(name: 'IncomingDevJobs', read: _readNothing),
    name: devJobsEndpoint,
    description: 'The jobs of the app, and the jobs that the workers changed. Dev-only.',
  ),
  _DataHandler((_) => {'jobs': activity.registry, 'runs': activity.jobs}),
);

/// Gives the route that runs one attempt of a scheduled job of the [activity].
_DevRoute _runJobRoute(String base, DevActivity activity) => (
  Endpoint.post(
    '$base/api/jobs/:name/run',
    name: devRunJobEndpoint,
    incoming: const RequestContract(name: 'IncomingDevRunJob', read: _readName),
    responses: const {200: ResponseSpec.empty()},
    authentication: .optional,
    idempotency: const Idempotency.notApplicable(reason: 'a dev tool that runs a job one more time'),
    issues: {NotFound.info},
    description: 'Runs one attempt of a scheduled job now. Dev-only.',
  ),
  _RunHandler(activity),
);

/// Gives the route that lists the outbox entries of the [activity].
_DevRoute _outboxRoute(String base, DevActivity activity) => (
  _devGet(
    '$base/api/outbox',
    const RequestContract(name: 'IncomingDevOutbox', read: _readNothing),
    name: devOutboxEndpoint,
    description: 'The outbox entries that the relay changed. Dev-only.',
  ),
  _DataHandler((_) => {'entries': activity.outbox}),
);

/// The name of the endpoint that gives the summaries of the kept traces.
const devRequestsEndpoint = 'GetDevRequests';

/// The name of the endpoint that gives one kept trace.
const devTraceEndpoint = 'GetDevTrace';

/// The name of the endpoint that gives the routes of the app.
const devRoutesEndpoint = 'GetDevRoutes';

/// The name of the endpoint that gives the contract snapshot.
const devContractsEndpoint = 'GetDevContracts';

/// The name of the endpoint that gives a dry run of a request.
const devExplainEndpoint = 'ExplainDevRequest';

/// The name of the endpoint that gives the jobs.
const devJobsEndpoint = 'GetDevJobs';

/// The name of the endpoint that runs a scheduled job now.
const devRunJobEndpoint = 'RunDevJob';

/// The name of the endpoint that gives the outbox entries.
const devOutboxEndpoint = 'GetDevOutbox';

/// The keys of `StoredTrace.data` that the summary of a request has.
const _summaryKeys = ['requestId', 'startedAt', 'duration', 'endpoint', 'routeTemplate', 'status', 'terminalNode'];
