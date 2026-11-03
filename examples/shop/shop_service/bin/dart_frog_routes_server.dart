/// Serves the shop with the `serve` of dart_frog, in mode A: one file route for each path, with `cadenceFrog`.
///
/// A dart_frog project makes the router from the files in `routes/`. This script makes the same router in code, so
/// the load benchmark can start it with no build step. Each path of the shop gets one route, and a last catch-all
/// with no routes gives the `404` of the engine.
library;

import 'package:cadence/cadence.dart' hide RequestContext;
import 'package:cadence_dart_frog/cadence_dart_frog.dart';
import 'package:dart_frog/dart_frog.dart' as frog;
import 'package:shop_service/shop_service.dart';

import 'dart_frog_server.dart';

Future<void> main() => serveDartFrog(fileRoutes(shopRoutes));

/// Gives a router with one route for each path of [routes], as the file routes of a dart_frog project.
frog.Handler fileRoutes(List<Route<Object?, Object?>> routes) {
  final router = frog.Router();
  final byPath = <String, Map<frog.HttpMethod, List<Route<Object?, Object?>>>>{};
  for (final route in routes) {
    final method = frog.HttpMethod.values.firstWhere((method) => method.value == route.endpoint.method.value);
    ((byPath[route.endpoint.path] ??= {})[method] ??= []).add(route);
  }
  for (final MapEntry(key: path, value: methods) in byPath.entries) {
    final names = [
      for (final part in path.split('/'))
        if (part.startsWith(':')) part.substring(1),
    ];
    router.all(path.replaceAllMapped(RegExp(r':(\w+)'), (match) => '<${match[1] ?? ''}>'), _fileRoute(methods, names));
  }
  router.all('/<path|.*>', (frog.RequestContext context, String _) => cadenceFrog(context, routes: const {}));
  return router.call;
}

/// Gives the handler of one file route, with a parameter for each name in [names].
// A route of dart_frog has a different parameter list for each path.
// ignore: prefer-explicit-function-type
Function _fileRoute(Map<frog.HttpMethod, List<Route<Object?, Object?>>> routes, List<String> names) => switch (names) {
  [] => (frog.RequestContext context) => cadenceFrog(context, routes: routes),
  [final a] => (frog.RequestContext context, String first) => cadenceFrog(
    context,
    routes: routes,
    pathParameters: {a: first},
  ),
  [final a, final b] => (frog.RequestContext context, String first, String second) => cadenceFrog(
    context,
    routes: routes,
    pathParameters: {a: first, b: second},
  ),
  _ => throw UnsupportedError('The shop has no path with more than two parameters.'),
};
