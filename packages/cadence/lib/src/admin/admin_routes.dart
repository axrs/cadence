/// The opt-in admin routes of an app: ping, health checks, metrics and information.
library;

import 'dart:convert';

import 'package:cadence_contract/cadence_contract.dart';

import '../auth/authenticator.dart';
import '../handler/api_handler.dart';
import '../handler/request_context.dart';
import '../http/encoded_body.dart';
import '../reply/payload.dart';
import '../reply/reply.dart';
import '../route/route.dart';
import '../support/clock.dart';
import '../telemetry/registry/metric_registry.dart';
import 'health_check.dart';

/// One of the admin routes. Use it in the `open` set of [adminRoutes].
enum AdminRoute {
  /// `GET <prefix>/ping`.
  ping,

  /// `GET <prefix>/health`.
  health,

  /// `GET <prefix>/metrics`.
  metrics,

  /// `GET <prefix>/info`.
  info,
}

/// The information that the route `GET <prefix>/info` gives.
final class AppInfo {
  /// Makes the information of the app [name] at the [version], with its [apiVersions].
  const AppInfo({required this.name, this.version, this.apiVersions = const []});

  /// The name of the app, for example `shop`.
  final String name;

  /// The version of the app, for example `1.4.0`, or `null`.
  final String? version;

  /// The API versions that the app serves, for example `['1', '2']`.
  final List<String> apiVersions;
}

/// The default access of a closed admin route: the scope `cadence:admin`.
const adminAccess = Access(scopes: {'cadence:admin'});

/// Gives the admin routes. Add them to the routes of the app. The app serves nothing of this until you add them.
///
/// ```dart
/// final routes = [...shopRoutes, ...adminRoutes<ShopDeps>(registry: registry, checks: checks, info: info)];
/// ```
///
/// - `GET <prefix>/ping` gives `200` with the text `pong`. It runs no check. Use it for liveness.
/// - `GET <prefix>/health` runs the [checks] at the same time. It gives `200` with each result if all are healthy.
///   Else it gives `503` with one `HealthCheckFailed` issue for each check that failed. `?only=<name>` runs one
///   check, for readiness. An unknown name gives `404`.
/// - `GET <prefix>/metrics` gives the [registry] in Dropwizard's JSON shape. `?filter=<prefix>` keeps the names
///   with that prefix. The entries of the admin routes are not in the result, unless the request has `?admin=true`.
/// - `GET <prefix>/info` gives the [info], the start time and the uptime in seconds. The start time is the time of
///   the [clock] when this function runs.
///
/// If [registry], [checks] or [info] is `null`, the function does not give that route. Each route is hidden, so
/// the OpenAPI document and the contract snapshot do not have it.
///
/// Each route requires authentication and the scope `cadence:admin`, the default [access]. An ordinary user of the
/// app does not have this scope, so the user cannot read the metrics or the info. Put a route in [open] to let each
/// caller use it, for example `{AdminRoute.ping, AdminRoute.health}` for a load balancer. You can give an
/// [authenticator] for the admin routes only, for example a static key. You can also give an [access] with other
/// scopes.
List<Route<Object?, D>> adminRoutes<D>({
  String prefix = '/_admin',
  MetricRegistry? registry,
  List<HealthCheck>? checks,
  AppInfo? info,
  Set<AdminRoute> open = const {},
  Authenticator<D>? authenticator,
  Access access = adminAccess,
  Clock clock = const Clock.system(),
}) {
  final router = _AdminRouter<D>(prefix: prefix, open: open, authenticator: authenticator, access: access);
  final started = clock.now();
  return [
    router.route(.ping, _pingSpec),
    if (checks != null) router.route(.health, _healthSpec(checks)),
    if (registry != null) router.route(.metrics, _metricsSpec(registry, prefix: prefix)),
    if (info != null) router.route(.info, _infoSpec(info, started: started, clock: clock)),
  ];
}

/// The endpoint and the handler of one admin route.
typedef _AdminSpec = ({
  String name,
  Checked<Object?> Function(RequestReader r) read,
  ApiHandler<Object?> handler,
  Set<IssueInfo> issues,
  String description,
});

const _AdminSpec _pingSpec = (
  name: 'AdminPing',
  read: _readNothing,
  handler: _PingHandler(),
  issues: {},
  description: 'Gives `pong`.',
);

_AdminSpec _healthSpec(List<HealthCheck> checks) => (
  name: 'AdminHealth',
  read: _readOnly,
  handler: _HealthHandler(checks),
  issues: {HealthCheckFailed.info, NotFound.info},
  description: 'Runs the health checks of the app.',
);

_AdminSpec _metricsSpec(MetricRegistry registry, {required String prefix}) => (
  name: 'AdminMetrics',
  read: _readFilter,
  handler: _MetricsHandler(registry, '$prefix/'),
  issues: const {},
  description: 'Gives the metrics of the process.',
);

_AdminSpec _infoSpec(AppInfo info, {required DateTime started, required Clock clock}) => (
  name: 'AdminInfo',
  read: _readNothing,
  handler: _InfoHandler(info, started, clock),
  issues: const {},
  description: 'Gives the name, the version and the uptime of the app.',
);

/// Makes the admin routes under one prefix. A route that is not open requires authentication and access.
final class _AdminRouter<D> {
  const _AdminRouter({required this.prefix, required this.open, required this.authenticator, required this.access});

  final String prefix;
  final Set<AdminRoute> open;
  final Authenticator<D>? authenticator;
  final Access access;

  /// Gives the route [which] with the endpoint and the handler of the [spec].
  Route<Object?, D> route(AdminRoute which, _AdminSpec spec) {
    final isOpen = open.contains(which);
    return Route.of(
      Endpoint.get(
        '$prefix/${which.name}',
        name: spec.name,
        incoming: RequestContract(name: 'Incoming${spec.name}', read: spec.read),
        responses: const {200: ResponseSpec.empty()},
        issues: spec.issues,
        authentication: isOpen ? .none : .required,
        access: isOpen ? .none : access,
        description: spec.description,
      ),
      (_) => spec.handler,
      authenticator: isOpen ? null : authenticator,
      hidden: true,
      neverShed: true,
    );
  }
}

Checked<Object?> _readNothing(RequestReader r) => r.build(() => null);

Checked<Object?> _readOnly(RequestReader r) {
  final only = r.query('only', const TextRule(minLength: 1));
  return r.build(() => only.value);
}

Checked<Object?> _readFilter(RequestReader r) {
  final filter = r.queryOr('filter', const TextRule(), '');
  final admin = r.queryOr('admin', const Flag(), false);
  return r.build(() => (filter.value, admin.value));
}

Reply _json(Object? data) => .ok(
  RawPayload(EncodedBody.bytes(utf8.encode(jsonEncode(data)), contentType: 'application/json')),
);

final class _PingHandler extends ActionHandler<Object?> {
  const _PingHandler();

  @override
  Future<Reply> handle(Object? incoming, RequestContext ctx) async =>
      Reply.ok(RawPayload(EncodedBody.bytes(utf8.encode('pong'), contentType: 'text/plain; charset=utf-8')));
}

final class _HealthHandler extends ActionHandler<Object?> {
  const _HealthHandler(this.checks);

  final List<HealthCheck> checks;

  @override
  Future<Reply> handle(Object? incoming, RequestContext ctx) async {
    final only = incoming as String?;
    final chosen = [
      for (final check in checks)
        if (only == null || check.name == only) check,
    ];
    if (only != null && chosen.isEmpty) {
      return Reply.fail(NotFound('health check', id: only), at: IssuePath.query / 'only');
    }
    final results = await HealthCheck.runAll(chosen);
    final failed = [
      for (final result in results)
        if (!result.health.isHealthy) result,
    ];
    if (failed.isNotEmpty) {
      final [first, ...rest] = [
        for (final result in failed) Issue(HealthCheckFailed(result.name, result.health.message ?? '')),
      ];
      return Reply.reject(Issues.of(first, rest: rest));
    }
    return _json({
      'healthy': true,
      'checks': {for (final result in results) result.name: result.toData()},
    });
  }
}

final class _MetricsHandler extends ActionHandler<Object?> {
  const _MetricsHandler(this.registry, this.adminPath);

  final MetricRegistry registry;
  final String adminPath;

  @override
  Future<Reply> handle(Object? incoming, RequestContext ctx) async {
    final (filter, admin) = incoming! as (String, bool);
    final outside = 'route=$adminPath';
    return _json(registry.toData(filter: filter, include: admin ? null : (name) => !name.contains(outside)));
  }
}

final class _InfoHandler extends ActionHandler<Object?> {
  const _InfoHandler(this.info, this.started, this.clock);

  final AppInfo info;
  final DateTime started;
  final Clock clock;

  @override
  Future<Reply> handle(Object? incoming, RequestContext ctx) async => _json({
    'name': info.name,
    'version': ?info.version,
    'apiVersions': info.apiVersions,
    'started': started.toUtc().toIso8601String(),
    'uptime': clock.now().difference(started).inSeconds,
  });
}
