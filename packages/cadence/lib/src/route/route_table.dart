/// The routes of an app, and the match of a request to a route.
library;

import 'package:cadence_contract/cadence_contract.dart';

import 'path_template.dart';
import 'route.dart';

/// The result of [RouteTable.find].
sealed class RouteLookup<D> {
  const RouteLookup();
}

/// A route matches the method and the path.
final class RouteMatched<D> extends RouteLookup<D> {
  /// Makes the result for the [route] with the [parameters] of the path.
  const RouteMatched(this.route, this.parameters);

  /// The route that matches.
  final Route<Object?, D> route;

  /// The decoded values of the parameters of the path.
  final Map<String, String> parameters;
}

/// No route matches the path. The engine gives `404`.
final class RouteNotFound<D> extends RouteLookup<D> {
  /// Makes the result.
  const RouteNotFound();
}

/// A route matches the path, but not the method. The engine gives `405` with the header `Allow`.
final class RouteMethodNotAllowed<D> extends RouteLookup<D> {
  /// Makes the result with the [allowed] methods for the path.
  const RouteMethodNotAllowed(this.allowed);

  /// The methods that the path accepts.
  final Set<HttpMethod> allowed;

  /// The value of the header `Allow`, for example `GET, HEAD, POST`.
  String get allowHeader => allowed.map((method) => method.value).join(', ');
}

/// The routes of an app.
///
/// A literal segment is more specific than a parameter. If two routes match a path, the route with a literal
/// segment at the first place where they are different wins. A `HEAD` request uses the `GET` route of the path, if
/// the path has no `HEAD` route.
final class RouteTable<D> {
  RouteTable._(this._entries);

  final List<_Entry<D>> _entries;

  /// Makes the table of the [routes].
  ///
  /// The result is a `Fail` with the issues of all routes if one of these conditions is true:
  ///
  /// - A path template is not correct. The issue is `InvalidFormat`.
  /// - Two routes have the same endpoint name. The issue is `DuplicateItem` with `by: 'name'`.
  /// - Two routes have the same method and the same path. The names of the parameters can be different. The issue is
  ///   `DuplicateItem` with `by: 'routeKey'`.
  ///
  /// The `index` of a `DuplicateItem` is the index of the first route in [routes]. Each issue has a `Because` hint
  /// that starts with the name of the endpoint. `App.build` gives these issues with the other issues at startup.
  static Checked<RouteTable<D>> build<D>(List<Route<Object?, D>> routes) {
    final entries = <_Entry<D>>[];
    final issues = <Issue>[];
    final names = <String, int>{};
    final shapes = <String, int>{};
    void duplicate(int first, String by, String reason) => issues.add(
      Issue(
        DuplicateItem(first, by: by),
        source: IssueSource.internal,
        hint: Because(reason),
      ),
    );
    for (final (index, route) in routes.indexed) {
      final name = route.endpoint.name;
      if (names[name] case final first?) {
        duplicate(first, 'name', '$name: the route ${routes[first].endpoint.routeKey} has the same name');
      } else {
        names[name] = index;
      }
      switch (PathTemplate.parse(route.endpoint.path)) {
        case Pass(value: final template):
          entries.add(_Entry(route, template));
          final shape = '${route.endpoint.method.value} ${_shapeOf(template)}';
          if (shapes[shape] case final first?) {
            duplicate(
              first,
              'routeKey',
              '$name: the route ${routes[first].endpoint.name} has the same method and path',
            );
          } else {
            shapes[shape] = index;
          }
        case Fail(issues: final problems):
          for (final problem in problems) {
            final reason = (problem.hint as Because?)?.reason ?? problem.code;
            issues.add(
              Issue(
                problem.kind,
                source: problem.source,
                received: problem.received,
                hint: Because('${route.endpoint.name}: $reason'),
              ),
            );
          }
      }
    }
    if (issues.isNotEmpty) return Fail(Issues.of(issues.first, issues.skip(1)));
    return Pass(RouteTable._(List.unmodifiable(entries)));
  }

  /// The path of [template] with `{}` for each parameter, for example `/products/{}`.
  static String _shapeOf(PathTemplate template) => [
    for (final segment in template.segments)
      switch (segment) {
        LiteralSegment(:final text) => '/$text',
        ParameterSegment() => '/{}',
      },
  ].join();

  /// The routes, in the sequence that the app gave.
  List<Route<Object?, D>> get routes => [for (final entry in _entries) entry.route];

  /// The route keys of the routes, in the sequence that the app gave, for example `GET /products/{productId}`.
  ///
  /// A tool uses the keys to make the routes of an API gateway.
  List<String> routeKeys() => [for (final entry in _entries) entry.route.endpoint.routeKey];

  /// The route with the endpoint name [name], or `null` if no route has the name.
  ///
  /// An adapter uses it when the name of the route comes with the request, for example in a header.
  Route<Object?, D>? byName(String name) {
    for (final entry in _entries) {
      if (entry.route.endpoint.name == name) return entry.route;
    }
    return null;
  }

  /// The route with the route key [key], or `null` if no route has the key.
  ///
  /// The key must be the same as [routeKeys] gives, for example `GET /products/{productId}`. The Lambda adapter
  /// uses it with the `routeKey` of an API Gateway event.
  Route<Object?, D>? byRouteKey(String key) {
    for (final entry in _entries) {
      if (entry.route.endpoint.routeKey == key) return entry.route;
    }
    return null;
  }

  /// Finds the route for the [method] and the encoded [path] of a request. This method does not throw.
  RouteLookup<D> find(HttpMethod method, String path) {
    final matches = <(_Entry<D>, Map<String, String>)>[];
    for (final entry in _entries) {
      if (entry.template.match(path) case final parameters?) matches.add((entry, parameters));
    }
    if (matches.isEmpty) return RouteNotFound<D>();
    for (final wanted in [method, if (method == HttpMethod.head) HttpMethod.get]) {
      (_Entry<D>, Map<String, String>)? best;
      for (final match in matches) {
        if (match.$1.route.endpoint.method != wanted) continue;
        if (best == null || _moreSpecific(match.$1.template, best.$1.template)) best = match;
      }
      if (best case (final entry, final parameters)) return RouteMatched(entry.route, parameters);
    }
    return RouteMethodNotAllowed(_methodsOf(matches.map((match) => match.$1)));
  }

  /// The methods that the encoded [path] accepts. It is empty if no route matches the path.
  Set<HttpMethod> allowedMethods(String path) =>
      _methodsOf(_entries.where((entry) => entry.template.match(path) != null));

  /// The methods of [entries]. If there is `GET`, the set also has `HEAD`.
  static Set<HttpMethod> _methodsOf(Iterable<_Entry<Object?>> entries) {
    final methods = {for (final entry in entries) entry.route.endpoint.method};
    if (methods.contains(HttpMethod.get)) methods.add(HttpMethod.head);
    return methods;
  }

  /// Whether [a] is more specific than [b]: at the first segment where they are different, [a] has a literal.
  static bool _moreSpecific(PathTemplate a, PathTemplate b) {
    for (var i = 0; i < a.segments.length && i < b.segments.length; i++) {
      final (x, y) = (a.segments[i], b.segments[i]);
      if (x is LiteralSegment && y is ParameterSegment) return true;
      if (x is ParameterSegment && y is LiteralSegment) return false;
    }
    return false;
  }
}

final class _Entry<D> {
  const _Entry(this.route, this.template);

  final Route<Object?, D> route;
  final PathTemplate template;
}
