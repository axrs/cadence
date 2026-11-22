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

/// A route matches the path, but not in the API version of the request. The engine gives `404` with the hint
/// `AvailableIn`.
final class RouteNotInVersion<D> extends RouteLookup<D> {
  /// Makes the result.
  const RouteNotInVersion();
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
///
/// Each route serves the `Endpoint.versions` of its endpoint. If a lookup gives a version, the table uses only the
/// routes that serve that version.
final class RouteTable<D> {
  RouteTable._(this._entries);

  final List<_Entry<D>> _entries;

  /// Makes the table of the [routes].
  ///
  /// The result is a `Fail` with the issues of all routes if one of these conditions is true:
  ///
  /// - A path template is not correct. The issue is `InvalidFormat`.
  /// - Two routes have the same endpoint name. The issue is `DuplicateItem` with `by: 'name'`.
  /// - Two routes have the same method, the same path and versions that overlap. The names of the parameters can be
  ///   different. The issue is `DuplicateItem` with `by: 'routeKey'`.
  ///
  /// The `index` of a `DuplicateItem` is the index of the first route in [routes]. Each issue has a `Because` hint
  /// that starts with the name of the endpoint. `App.build` gives these issues with the other issues at startup.
  static Checked<RouteTable<D>> build<D>(List<Route<Object?, D>> routes) {
    final entries = <_Entry<D>>[];
    final issues = <Issue>[];
    final names = <String, int>{};
    final shapes = <String, List<int>>{};
    void duplicate(int first, String by, String reason) => issues.add(
      Issue(
        DuplicateItem(first, by: by),
        source: .internal,
        hint: Because(reason),
      ),
    );
    for (final (index, route) in routes.indexed) {
      final name = route.endpoint.name;
      if (names[name] case final first?) {
        // The index comes from this list, so it is always in the range.
        // ignore: avoid-unsafe-collection-methods
        duplicate(first, 'name', '$name: the route ${routes[first].endpoint.routeKey} has the same name.');
      } else {
        names[name] = index;
      }
      switch (PathTemplate.parse(route.endpoint.path)) {
        case Pass(value: final template):
          entries.add(_Entry(route, template));
          final shape = '${route.endpoint.method.value} ${_shapeOf(template)}';
          final same = shapes.putIfAbsent(shape, () => []);
          final versions = route.endpoint.versions;
          // The index comes from this list, so it is always in the range.
          // ignore: avoid-unsafe-collection-methods
          if (same.where((first) => routes[first].endpoint.versions.overlaps(versions)).firstOrNull case final first?) {
            // ignore: avoid-unsafe-collection-methods
            final other = routes[first].endpoint;
            final overlap = versions == .all && other.versions == .all ? '' : ', and versions that overlap';
            duplicate(first, 'routeKey', '$name: the route ${other.name} has the same method and path$overlap.');
          } else {
            same.add(index);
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
    if (Issues.tryOf(issues) case final found?) return Fail(found);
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
  ///
  /// If you give a [version], only the routes that serve it match. If a route matches the path in a different
  /// version only, the result is [RouteNotInVersion].
  RouteLookup<D> find(HttpMethod method, String path, {ApiVersion? version}) {
    final all = <(_Entry<D>, Map<String, String>)>[];
    for (final entry in _entries) {
      if (entry.template.match(path) case final parameters?) all.add((entry, parameters));
    }
    if (all.isEmpty) return RouteNotFound<D>();
    final matches = [
      for (final match in all)
        if (version == null || match.$1.route.endpoint.versions.contains(version)) match,
    ];
    if (matches.isEmpty) return RouteNotInVersion<D>();
    // A `HEAD` request also matches a `GET` route. The more specific template wins, so `HEAD /p/new` goes to
    // `GET /p/new`, not to `HEAD /p/:id`. With templates of the same rank, the route of the method itself wins.
    final wanted = {method, if (method == HttpMethod.head) HttpMethod.get};
    (_Entry<D>, Map<String, String>)? best;
    for (final match in matches) {
      final matchMethod = match.$1.route.endpoint.method;
      if (!wanted.contains(matchMethod)) continue;
      final current = best;
      if (current == null || _moreSpecific(match.$1.template, current.$1.template)) {
        best = match;
      } else if (!_moreSpecific(current.$1.template, match.$1.template) &&
          matchMethod == method &&
          current.$1.route.endpoint.method != method) {
        best = match;
      }
    }
    if (best case (final entry, final parameters)) return RouteMatched(entry.route, parameters);
    return RouteMethodNotAllowed(_methodsOf(matches.map((match) => match.$1)));
  }

  /// The methods that the encoded [path] accepts. It is empty if no route matches the path.
  ///
  /// If you give a [version], the result has only the methods of the routes that serve it.
  Set<HttpMethod> allowedMethods(String path, {ApiVersion? version}) => _methodsOf(
    _entries.where(
      (entry) =>
          entry.template.match(path) != null && (version == null || entry.route.endpoint.versions.contains(version)),
    ),
  );

  /// The versions of [known] in which a route matches the encoded [path], for the hint `AvailableIn`.
  ///
  /// If you give a [method], only the routes of that method count.
  List<ApiVersion> availableIn(String path, List<ApiVersion> known, {HttpMethod? method}) {
    final entries = [
      for (final entry in _entries)
        if (entry.template.match(path) != null && (method == null || entry.route.endpoint.method == method)) entry,
    ];
    return [
      for (final version in known)
        if (entries.any((entry) => entry.route.endpoint.versions.contains(version))) version,
    ];
  }

  /// The methods of [entries]. If there is `GET`, the set also has `HEAD`.
  static Set<HttpMethod> _methodsOf(Iterable<_Entry<Object?>> entries) {
    final methods = {for (final entry in entries) entry.route.endpoint.method};
    if (methods.contains(HttpMethod.get)) methods.add(HttpMethod.head);
    return methods;
  }

  /// Whether [a] is more specific than [b]: at the first segment where they are different, [a] has a literal.
  static bool _moreSpecific(PathTemplate a, PathTemplate b) {
    for (var i = 0; i < a.segments.length && i < b.segments.length; i++) {
      // The loop keeps the index in the range of the list.
      // ignore: avoid-unsafe-collection-methods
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
