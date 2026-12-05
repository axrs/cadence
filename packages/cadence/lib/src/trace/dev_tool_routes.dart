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

/// The largest number of traces that `?limit=` can ask for.
const _maxLimit = 1000;

/// The number of traces with no `?limit=`.
const _defaultLimit = 50;

/// The maximum length of a request id or of a name.
const _maxNameLength = 200;

/// The maximum length of a value or a target in a body of the dev tools.
const _maxTextLength = 8000;

/// The maximum length of a body that the dev tools send again.
const _maxBodyLength = 1000000;

Checked<Object?> _readNothing(RequestReader r) => r.build(() => null);

Checked<Object?> _readLimit(RequestReader r) {
  final limit = r.queryOr('limit', const Integer(min: 1, max: _maxLimit), _defaultLimit);
  return r.build(() => limit.value);
}

Checked<Object?> _readRequestId(RequestReader r) {
  final requestId = r.path('requestId', const TextRule(minLength: 1, maxLength: _maxNameLength));
  return r.build(() => requestId.value);
}

Checked<Object?> _readName(RequestReader r) {
  final name = r.path('name', const TextRule(minLength: 1, maxLength: _maxNameLength));
  return r.build(() => name.value);
}

/// A request that the explain route runs as a dry run.
final class _Explained {
  const _Explained({required this.method, required this.target, required this.headers, required this.body});

  final String method;
  final String target;
  final List<(String, String)> headers;
  final String? body;
}

Checked<(String, String)> _readHeader(ObjectReader f) {
  final name = f.required('name', const TextRule(minLength: 1, maxLength: _maxNameLength));
  final value = f.required('value', const TextRule(maxLength: _maxTextLength));
  return f.build(() => (name.value, value.value));
}

Checked<_Explained> _readExplained(ObjectReader f) {
  final method = f.required('method', const TextRule(minLength: 1, maxLength: 20));
  final target = f.required('target', const TextRule(minLength: 1, maxLength: _maxTextLength));
  final headers = f.withDefault(
    'headers',
    const Many(ObjectRule(_readHeader), maxItems: 100),
    const <(String, String)>[],
  );
  final body = f.optional('body', const TextRule(maxLength: _maxBodyLength));
  return f.build(
    () => _Explained(method: method.value, target: target.value, headers: headers.value, body: body.value),
  );
}

Checked<Object?> _readExplain(RequestReader r) {
  final body = r.body(const ObjectRule(_readExplained));
  return r.build(() => body.value);
}

Reply _json(Object? data) {
  final bytes = utf8.encode(jsonEncode(data));
  return Reply.ok(
    Rendered({.json: () => Pass(EncodedBody.bytes(bytes, contentType: 'application/json'))}),
  );
}

/// Gives the summaries of the newest kept traces.
final class _RequestsHandler extends ActionHandler<Object?> {
  const _RequestsHandler(this.traces);

  final TraceStore traces;

  @override
  Future<Reply> handle(Object? incoming, RequestContext ctx) async => switch (await traces.recent(
    limit: incoming! as int,
  )) {
    Pass(value: final kept) => _json({
      'requests': [
        for (final trace in kept)
          {
            for (final key in _summaryKeys) key: ?trace.data[key],
          },
      ],
    }),
    Fail(:final issues) => Reply.reject(issues),
  };
}

/// Gives one kept trace, or `404`.
final class _TraceHandler extends ResourceHandler<Object?, StoredTrace> {
  const _TraceHandler(this.traces);

  final TraceStore traces;

  @override
  Future<Lookup<StoredTrace>> load(Object? incoming, RequestContext ctx) async =>
      switch (await traces.find(incoming! as String)) {
        Pass(value: final trace?) => Lookup.found(trace),
        Pass() => const Lookup.missing(),
        Fail(:final issues) => Lookup.failed(issues),
      };

  @override
  Future<Reply> handleFound(Object? incoming, StoredTrace resource, RequestContext ctx) async => _json(resource.data);
}

/// Runs one attempt of a scheduled job now.
final class _RunHandler extends ActionHandler<Object?> {
  const _RunHandler(this.activity);

  final DevActivity activity;

  @override
  Future<Reply> handle(Object? incoming, RequestContext ctx) async =>
      switch (await activity.runNow(incoming! as String)) {
        Pass(:final value) => _json(value),
        Fail(:final issues) => Reply.reject(issues),
      };
}

/// Gives the result of a dry run of the request in the body.
final class _ExplainHandler extends ActionHandler<Object?> {
  const _ExplainHandler(this.explain, this.redaction);

  final Future<Handled> Function(RawRequest request) explain;
  final Redaction redaction;

  @override
  Future<Reply> handle(Object? incoming, RequestContext ctx) async {
    final explained = incoming! as _Explained;
    final target = explained.target.startsWith('/') ? explained.target : '/${explained.target}';
    var headers = const Headers.empty();
    for (final (name, value) in explained.headers) {
      headers = headers.add(name, value);
    }
    final body = explained.body;
    final handled = await explain(
      RawRequest(
        method: HttpMethod(explained.method.toUpperCase()),
        uri: Uri.parse('http://localhost$target'),
        headers: headers,
        body: body == null ? RequestBody.empty() : RequestBody.bytes(utf8.encode(body)),
        meta: RequestMeta(requestId: RequestId('explain_${ctx.requestId}'), source: 'explain'),
      ),
    );
    return switch (StoredTrace.of(handled.trace, redaction: redaction)) {
      Pass(:final value) => _json({'status': handled.response.status, 'trace': value.data}),
      Fail(:final issues) => Reply.reject(issues),
    };
  }
}

/// Gives the Data that [data] makes for the request.
final class _DataHandler extends ActionHandler<Object?> {
  const _DataHandler(this.data);

  final Object? Function(RequestContext ctx) data;

  @override
  Future<Reply> handle(Object? incoming, RequestContext ctx) async => _json(data(ctx));
}

/// Accepts a request only from this computer, and not from a page of another site.
///
/// The dev tools need no credential. A page of another site can send a request to `localhost`, and a host name that
/// the page controls can point to `127.0.0.1` (DNS rebinding). Thus the guard refuses a request with `403` if one of
/// these is true:
///
/// 1. The adapter knows the client address, and it is not a loopback address.
/// 2. The `Host` header is not `localhost`, `127.0.0.1` or `[::1]`, with or without a port.
/// 3. The `Origin` header is there, and it is not the origin of the `Host` header.
/// 4. The `Sec-Fetch-Site` header is `cross-site`.
///
/// A client on the network can send `Host: localhost`, so the guard also examines the client address. A request with
/// no `Host` header passes, for example a request in a test. A browser always sends the header. In a container, a
/// client on the host computer has the address of the bridge, not a loopback address, so the guard refuses it.
final class _LocalOnly<D> implements Authenticator<D> {
  const _LocalOnly();

  static const _hosts = {'localhost', '127.0.0.1', '[::1]'};

  @override
  Future<AuthOutcome> authenticate(RawRequest request, D deps) async {
    if (request.meta.clientIp case final ip? when !_isLoopback(ip)) return _refused('not_local');
    final headers = request.headers;
    final host = headers.first('host')?.trim().toLowerCase();
    if (host != null && !_hosts.contains(_withoutPort(host))) return _refused('not_local');
    final origin = headers.first('origin')?.trim().toLowerCase();
    if (origin != null && (host == null || origin != 'http://$host' && origin != 'https://$host')) {
      return _refused('cross_origin');
    }
    if (headers.first('sec-fetch-site')?.trim().toLowerCase() == 'cross-site') return _refused('cross_site');
    return const Anonymous();
  }

  /// Whether [ip] is a loopback address: `127.0.0.0/8`, `::1`, or `127.0.0.0/8` mapped to IPv6.
  static bool _isLoopback(String ip) {
    final address = ip.trim().toLowerCase();
    if (address == '::1' || address == '0:0:0:0:0:0:0:1') return true;
    final v4 = address.startsWith('::ffff:') ? address.substring(7) : address;
    final parts = v4.split('.');
    return parts.length == 4 && parts.first == '127' && parts.every((part) => int.tryParse(part) != null);
  }

  /// Gives the [host] with no port, for example `localhost` for `localhost:8080`, and `[::1]` for `[::1]:8080`.
  static String _withoutPort(String host) {
    if (host.startsWith('[')) {
      final end = host.indexOf(']');
      return end < 0 ? host : host.substring(0, end + 1);
    }
    final colon = host.indexOf(':');
    return colon < 0 ? host : host.substring(0, colon);
  }

  static Refused _refused(String reason) => .new(Issues.single(Forbidden(reason: reason)));

  @override
  String toString() => '_LocalOnly';
}
