/// The ways that a Lambda function chooses the routes that serve an event.
library;

import 'dart:io';

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';

import 'event_format.dart';

/// Gives the app that answers the [request] of the [event].
///
/// The app can be the full app, or an app with only some routes. If the event names a route that the app does not
/// have, gives a `Fail`. The runtime then sends the issues to `/invocation/{id}/error`.
typedef Dispatcher = Checked<App<Object?, Object?>> Function(Map<String, Object?> event, RawRequest request);

/// Chooses the routes that serve each event of a Lambda function.
///
/// A deployment chooses a layout of functions:
///
/// - One function for all routes, or for each group of routes: use [Dispatch.byRouteKeyOrPath].
/// - One function for each route: use [Dispatch.byEnv], or [Dispatch.byName].
///
/// In each layout, the engine of the app does the remaining steps. For example, it gives `405` with `Allow`.
final class Dispatch {
  /// Makes a dispatch that calls [prepare] one time, with the app that `init` made.
  ///
  /// If [prepare] gives a `Fail`, the runtime sends the issues to `/init/error`.
  const Dispatch(this.prepare);

  /// Uses the route key of the event, or else the path of the request.
  ///
  /// - API Gateway v2 gives `routeKey`, for example `GET /products/{productId}`.
  /// - API Gateway v1 gives `httpMethod` and `resource`.
  ///
  /// If routes of the app have the route key of the event, only those routes serve the event. API Gateway did the
  /// routing, so the app does not match the path to a different route. The versions of one route have the same
  /// route key, so each version serves its events. Otherwise, for example for `$default`,
  /// `{proxy+}` or a load balancer, the app finds the route by the method and the path.
  factory Dispatch.byRouteKeyOrPath() => Dispatch((app) {
    final only = _Only(app);
    return Pass((event, request) {
      final key = routeKeyOf(event);
      if (key == null) return Pass(app);
      return only.byRouteKey(key) ?? Pass(app);
    });
  });

  /// Uses the endpoint name in the request header [header], for example `x-api-handler-name`.
  ///
  /// If the request has no [header], the app finds the route by the method and the path. If the header names no
  /// route of the app, gives a `Fail` with `NotFound`.
  ///
  /// Let only the gateway set the [header]. Remove the header of the client in the integration. If a client sets
  /// the header, the client can choose a route that the gateway does not send to this function.
  factory Dispatch.byName(String header) => Dispatch((app) {
    final only = _Only(app);
    return Pass((event, request) {
      final name = request.header(header);
      return name == null ? Pass(app) : only(name);
    });
  });

  /// Uses the endpoint name in the environment variable [variable], for example `CADENCE_ROUTE`.
  ///
  /// The function serves only that route. If the variable is not set, or if it names no route of the app, the
  /// runtime reports a `Fail` to `/init/error`. The default [environment] is the environment of the process.
  factory Dispatch.byEnv(String variable, {Map<String, String>? environment}) => Dispatch((app) {
    final name = (environment ?? Platform.environment)[variable];
    if (name == null || name.isEmpty) {
      return Fail(
        Issues.single(
          const Required(),
          at: IssuePath.root / 'environment' / variable,
          hint: const Because('Set the variable to the name of an endpoint.'),
        ),
      );
    }
    final served = _Only(app)(name);
    return switch (served) {
      Pass(:final value) => Pass((event, request) => Pass(value)),
      Fail(:final issues) => Fail(issues),
    };
  });

  /// Gives the [Dispatcher] for the app that `init` made. The runtime calls it one time.
  final Checked<Dispatcher> Function(App<Object?, Object?> app) prepare;
}

/// Gives the route key of an API Gateway [event], for example `GET /products/{productId}`.
///
/// If the event has no route key, gives `null`. A load balancer gives no route key, and the key `$default` of
/// API Gateway v2 is not a route key of a route.
String? routeKeyOf(Map<String, Object?> event) {
  if (textAt(event, 'routeKey') case final key? when key != r'$default') return key;
  if ((textAt(event, 'httpMethod'), textAt(event, 'resource')) case (final method?, final resource?)) {
    return '$method $resource';
  }
  return null;
}

/// Makes the app with only one route, and keeps it for the next events with the same route.
///
/// It keeps an app only for a route of the app. A name of no route gives a new `Fail` each time, so many unknown
/// names do not make the memory grow.
final class _Only {
  _Only(this.app) : _routes = _byName(app.routes);

  final App<Object?, Object?> app;

  /// The first route with each endpoint name.
  final Map<String, Route<Object?, Object?>> _routes;
  final Map<String, Checked<App<Object?, Object?>>> _apps = {};
  final Map<String, Checked<App<Object?, Object?>>?> _keys = {};

  Checked<App<Object?, Object?>> call(String name) {
    final route = _routes[name];
    if (route == null) return _unknown(name);
    return _apps[name] ??= app.only([route]);
  }

  /// Gives the app with each route that has the route [key], or `null` if no route has it. Each version of a route
  /// has the same key, so the app has all of them.
  Checked<App<Object?, Object?>>? byRouteKey(String key) => _keys.putIfAbsent(key, () {
    final routes = [
      for (final route in app.routes)
        if (route.endpoint.routeKey == key) route,
    ];
    return routes.isEmpty ? null : app.only(routes);
  });

  /// Gives the first route with each endpoint name.
  ///
  /// A map keeps the last value of a key, so read the routes from the end.
  static Map<String, Route<Object?, Object?>> _byName(List<Route<Object?, Object?>> routes) => {
    for (final route in routes.reversed) route.endpoint.name: route,
  };

  static Checked<App<Object?, Object?>> _unknown(String name) => Fail(
    Issues.single(
      const NotFound('route'),
      at: IssuePath.root / 'routes' / name,
      hint: const Because('The app has no route with this endpoint name.'),
    ),
  );
}
