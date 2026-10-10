/// The dev-only `/_cadence` routes that give the data of the trace explorer.
library;

import 'dart:convert';

import 'package:cadence_contract/cadence_contract.dart';

import '../app/route_listing.dart';
import '../handler/api_handler.dart';
import '../handler/lookup.dart';
import '../handler/request_context.dart';
import '../http/encoded_body.dart';
import '../http/media_type.dart';
import '../openapi/contract_snapshot.dart';
import '../reply/payload.dart';
import '../reply/reply.dart';
import '../route/route.dart';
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
/// Each route is hidden and dev-only. `App.build` fails if the app has a dev-only route and the environment is
/// production, so the app never gives traces to a caller in production. The routes have no authentication.
List<Route<Object?, D>> devToolRoutes<D>(
  Iterable<Route<Object?, D>> routes, {
  required TraceStore traces,
  String path = '/_cadence',
}) {
  final listed = List<Route<Object?, D>>.unmodifiable(routes);
  Route<Object?, D> route(Endpoint<Object?> endpoint, ApiHandler<Object?> handler) =>
      Route<Object?, D>.of(endpoint, (_) => handler, hidden: true, devOnly: true);
  return [
    route(
      Endpoint<Object?>.get(
        '$path/api/requests',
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
        '$path/api/traces/:requestId',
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
        '$path/api/routes',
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
        '$path/api/contracts',
        name: devContractsEndpoint,
        incoming: const RequestContract<Object?>(name: 'IncomingDevContracts', read: _readNothing),
        responses: const {200: ResponseSpec.empty()},
        authentication: Authentication.none,
        description: 'The contract snapshot of the API version of the request. Dev-only.',
      ),
      _DataHandler((ctx) => contractSnapshotData(listed, version: ctx.version)),
    ),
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

/// Gives the Data that [data] makes for the request.
final class _DataHandler extends ActionHandler<Object?> {
  const _DataHandler(this.data);

  final Object? Function(RequestContext ctx) data;

  @override
  Future<Reply> handle(Object? incoming, RequestContext ctx) async => _json(data(ctx));
}
