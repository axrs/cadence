/// The dev-only `/_cadence` routes that give the data of the trace explorer.
library;

import 'dart:convert';

import 'package:cadence_contract/cadence_contract.dart';

import '../app/app.dart';
import '../app/route_listing.dart';
import '../handler/api_handler.dart';
import '../handler/lookup.dart';
import '../handler/request_context.dart';
import '../http/encoded_body.dart';
import '../http/headers.dart';
import '../http/media_type.dart';
import '../http/raw_request.dart';
import '../http/request_body.dart';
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
/// production, so the app never gives traces to a caller in production. The routes have no authentication.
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
  final listed = List<Route<Object?, D>>.unmodifiable(routes);
  Route<Object?, D> route(Endpoint<Object?> endpoint, ApiHandler<Object?> handler) =>
      Route<Object?, D>.of(endpoint, (_) => handler, hidden: true, devOnly: true);
  return [
    route(
      Endpoint<Object?>.get(
        '$base/api/requests',
        name: devRequestsEndpoint,
        incoming: const RequestContract<Object?>(name: 'IncomingDevRequests', read: _readLimit),
        responses: const {200: ResponseSpec.empty()},
        authentication: Authentication.none,
        description: 'The newest kept traces, as summaries. Dev-only.',
      ),
      _RequestsHandler(traces),
    ),
    route(
      Endpoint<Object?>.get(
        '$base/api/traces/:requestId',
        name: devTraceEndpoint,
        incoming: const RequestContract<Object?>(name: 'IncomingDevTrace', read: _readRequestId),
        responses: const {200: ResponseSpec.empty()},
        authentication: Authentication.none,
        issues: {NotFound.info},
        description: 'One kept trace. Dev-only.',
      ),
      _TraceHandler(traces),
    ),
    route(
      Endpoint<Object?>.get(
        '$base/api/routes',
        name: devRoutesEndpoint,
        incoming: const RequestContract<Object?>(name: 'IncomingDevRoutes', read: _readNothing),
        responses: const {200: ResponseSpec.empty()},
        authentication: Authentication.none,
        description: 'The routes of the app. Dev-only.',
      ),
      _DataHandler(
        (_) => {
          'routes': [for (final route in listed) RouteEntry.of(route.endpoint).toData()],
        },
      ),
    ),
    route(
      Endpoint<Object?>.get(
        '$base/api/contracts',
        name: devContractsEndpoint,
        incoming: const RequestContract<Object?>(name: 'IncomingDevContracts', read: _readNothing),
        responses: const {200: ResponseSpec.empty()},
        authentication: Authentication.none,
        description: 'The contract snapshot of the API version of the request. Dev-only.',
      ),
      _DataHandler((ctx) => contractSnapshotData(listed, version: ctx.version, namespace: namespace)),
    ),
    if (explain != null)
      route(
        Endpoint<Object?>.post(
          '$base/api/explain',
          name: devExplainEndpoint,
          incoming: const RequestContract<Object?>(
            name: 'IncomingDevExplain',
            read: _readExplain,
            body: BodyRule.required,
          ),
          responses: const {200: ResponseSpec.empty()},
          authentication: Authentication.none,
          idempotency: const Idempotency.notApplicable(reason: 'a dry run changes no data'),
          description: 'A dry run of a request. Dev-only.',
        ),
        _ExplainHandler(explain, redaction),
      ),
    if (activity != null) ...[
      route(
        Endpoint<Object?>.get(
          '$base/api/jobs',
          name: devJobsEndpoint,
          incoming: const RequestContract<Object?>(name: 'IncomingDevJobs', read: _readNothing),
          responses: const {200: ResponseSpec.empty()},
          authentication: Authentication.none,
          description: 'The jobs of the app, and the jobs that the workers changed. Dev-only.',
        ),
        _DataHandler((_) => {'jobs': activity.registry, 'runs': activity.jobs}),
      ),
      route(
        Endpoint<Object?>.post(
          '$base/api/jobs/:name/run',
          name: devRunJobEndpoint,
          incoming: const RequestContract<Object?>(name: 'IncomingDevRunJob', read: _readName),
          responses: const {200: ResponseSpec.empty()},
          authentication: Authentication.none,
          idempotency: const Idempotency.notApplicable(reason: 'a dev tool that runs a job one more time'),
          issues: {NotFound.info},
          description: 'Runs one attempt of a scheduled job now. Dev-only.',
        ),
        _RunHandler(activity),
      ),
      route(
        Endpoint<Object?>.get(
          '$base/api/outbox',
          name: devOutboxEndpoint,
          incoming: const RequestContract<Object?>(name: 'IncomingDevOutbox', read: _readNothing),
          responses: const {200: ResponseSpec.empty()},
          authentication: Authentication.none,
          description: 'The outbox entries that the relay changed. Dev-only.',
        ),
        _DataHandler((_) => {'entries': activity.outbox}),
      ),
    ],
  ];
}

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

Checked<Object?> _readNothing(RequestReader r) => r.build(() => null);

Checked<Object?> _readLimit(RequestReader r) {
  final limit = r.queryOr('limit', const Integer(min: 1, max: 1000), 50);
  return r.build(limit.call);
}

Checked<Object?> _readRequestId(RequestReader r) {
  final requestId = r.path('requestId', const TextRule(minLength: 1, maxLength: 200));
  return r.build(requestId.call);
}

Checked<Object?> _readName(RequestReader r) {
  final name = r.path('name', const TextRule(minLength: 1, maxLength: 200));
  return r.build(name.call);
}

/// A request that the explain route runs as a dry run.
final class _Explained {
  const _Explained(this.method, this.target, this.headers, this.body);

  final String method;
  final String target;
  final List<(String, String)> headers;
  final String? body;
}

Checked<(String, String)> _readHeader(ObjectReader f) {
  final name = f.required('name', const TextRule(minLength: 1, maxLength: 200));
  final value = f.required('value', const TextRule(maxLength: 8000));
  return f.build(() => (name(), value()));
}

Checked<_Explained> _readExplained(ObjectReader f) {
  final method = f.required('method', const TextRule(minLength: 1, maxLength: 20));
  final target = f.required('target', const TextRule(minLength: 1, maxLength: 8000));
  final headers = f.withDefault(
    'headers',
    const Many(ObjectRule(_readHeader), maxItems: 100),
    const <(String, String)>[],
  );
  final body = f.optional('body', const TextRule(maxLength: 1000000));
  return f.build(() => _Explained(method(), target(), headers(), body()));
}

Checked<Object?> _readExplain(RequestReader r) {
  final body = r.body(const ObjectRule(_readExplained));
  return r.build(body.call);
}

Reply _json(Object? data) {
  final bytes = utf8.encode(jsonEncode(data));
  return Reply.ok(
    Rendered({MediaType.json: () => Pass(EncodedBody.bytes(bytes, contentType: 'application/json'))}),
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
        meta: RequestMeta(requestId: 'explain_${ctx.requestId}', source: 'explain'),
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
