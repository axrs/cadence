/// The routes of an app, and the match of a request to a route.
library;

import 'package:cadence_contract/cadence_contract.dart';

import 'path_template.dart';
import 'request_path.dart';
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
  RouteTable._(this._entries) : _bySegmentCount = _groupBySegmentCount(_entries);

  final List<_Entry<D>> _entries;

  /// The entries for each number of segments, in the sequence that the app gave. A path can match only the
  /// templates that have its number of segments.
  final Map<int, List<_Entry<D>>> _bySegmentCount;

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
    final builder = _TableBuilder<D>(routes);
    for (final (index, route) in routes.indexed) {
      builder.add(index, route);
    }
    if (Issues.tryOf(builder.issues) case final found?) return Fail(found);
    return Pass(RouteTable._(List.unmodifiable(builder.entries)));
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

  /// Matches the encoded [path] of a request with the routes. This method does not throw.
  ///
  /// The table splits and decodes the path one time, and tries only the routes that have the same number of
  /// segments. Use the result for each question about the path, for example the allowed methods and the route.
  RouteMatches<D> matches(String path) {
    final parsed = RequestPath.parse(path);
    if (parsed == null) return RouteMatches._([]);
    final candidates = _bySegmentCount[parsed.segments.length] ?? [];
    return RouteMatches._([
      for (final entry in candidates)
        if (entry.template.matchPath(parsed) case final parameters?) (entry, parameters),
    ]);
  }

  /// Finds the route for the [method] and the encoded [path] of a request. This method does not throw.
  ///
  /// If you give a [version], only the routes that serve it match. If a route matches the path in a different
  /// version only, the result is [RouteNotInVersion]. To ask more than one question about a path, use [matches].
  RouteLookup<D> find(HttpMethod method, String path, {ApiVersion? version}) =>
      matches(path).find(method, version: version);

  /// The methods that the encoded [path] accepts. It is empty if no route matches the path.
  ///
  /// If you give a [version], the result has only the methods of the routes that serve it.
  Set<HttpMethod> allowedMethods(String path, {ApiVersion? version}) => matches(path).allowedMethods(version: version);

  /// The versions of [known] in which a route matches the encoded [path], for the hint `AvailableIn`.
  ///
  /// If you give a [method], only the routes of that method count.
  List<ApiVersion> availableIn(String path, List<ApiVersion> known, {HttpMethod? method}) =>
      matches(path).availableIn(known, method: method);

  /// The [entries] for each number of segments of their templates. Each list keeps the sequence of [entries].
  static Map<int, List<_Entry<D>>> _groupBySegmentCount<D>(List<_Entry<D>> entries) {
    final groups = <int, List<_Entry<D>>>{};
    for (final entry in entries) {
      groups.putIfAbsent(entry.template.segments.length, () => []).add(entry);
    }
    return groups;
  }
}

/// The routes that match one encoded path, in the sequence that the app gave. [RouteTable.matches] makes it.
///
/// The questions about the path use these matches, and do not match the path again.
final class RouteMatches<D> {
  const RouteMatches._(this._matches);

  final List<_Match<D>> _matches;

  /// Finds the route for the [method]. This method does not throw.
  ///
  /// A literal segment is more specific than a parameter. If two routes match, the route with a literal segment at
  /// the first place where they are different wins. A `HEAD` request uses the `GET` route of the path, if the path
  /// has no `HEAD` route. If you give a [version], only the routes that serve it match. If a route matches the path
  /// in a different version only, the result is [RouteNotInVersion].
  RouteLookup<D> find(HttpMethod method, {ApiVersion? version}) {
    if (_matches.isEmpty) return RouteNotFound<D>();
    final served = _servedIn(version);
    if (served.isEmpty) return RouteNotInVersion<D>();
    if (_best(method, served) case (final entry, final parameters)) return RouteMatched(entry.route, parameters);
    return RouteMethodNotAllowed(_methodsOf(served.map((match) => match.$1)));
  }

  /// The methods that the path accepts. It is empty if no route matches the path.
  ///
  /// If you give a [version], the result has only the methods of the routes that serve it.
  Set<HttpMethod> allowedMethods({ApiVersion? version}) => _methodsOf(_servedIn(version).map((match) => match.$1));

  /// The versions of [known] in which a route matches the path, for the hint `AvailableIn`.
  ///
  /// If you give a [method], only the routes of that method count.
  List<ApiVersion> availableIn(List<ApiVersion> known, {HttpMethod? method}) {
    final endpoints = [
      for (final (entry, _) in _matches)
        if (method == null || entry.route.endpoint.method == method) entry.route.endpoint,
    ];
    return [
      for (final version in known)
        if (endpoints.any((endpoint) => endpoint.versions.contains(version))) version,
    ];
  }

  /// The matches of the routes that serve [version], or all matches if [version] is `null`.
  List<_Match<D>> _servedIn(ApiVersion? version) => [
    for (final match in _matches)
      if (version == null || match.$1.route.endpoint.versions.contains(version)) match,
  ];
}

/// A route that matches a path, with the decoded values of the parameters of the path.
typedef _Match<D> = (_Entry<D>, Map<String, String>);

/// The match of [matches] that a request with [method] gets, or `null` if no route accepts [method].
///
/// A `HEAD` request also matches a `GET` route. The more specific template wins, so `HEAD /p/new` goes to
/// `GET /p/new`, not to `HEAD /p/:id`. With templates of the same rank, the route of the method itself wins.
_Match<D>? _best<D>(HttpMethod method, List<_Match<D>> matches) {
  final wanted = {method, if (method == HttpMethod.head) HttpMethod.get};
  _Match<D>? best;
  for (final match in matches) {
    if (!wanted.contains(match.$1.route.endpoint.method)) continue;
    if (best == null || _wins(method, match.$1, best.$1)) best = match;
  }
  return best;
}

/// Whether [challenger] wins over [current], the best match until now, for a request with [method].
///
/// The more specific template wins. With templates of the same rank, the route of [method] itself wins over the
/// `GET` route of a `HEAD` request. Otherwise the first route wins.
bool _wins(HttpMethod method, _Entry<Object?> challenger, _Entry<Object?> current) {
  if (_moreSpecific(challenger.template, current.template)) return true;
  if (_moreSpecific(current.template, challenger.template)) return false;
  return challenger.route.endpoint.method == method && current.route.endpoint.method != method;
}

/// The methods of [entries]. If there is `GET`, the set also has `HEAD`.
Set<HttpMethod> _methodsOf(Iterable<_Entry<Object?>> entries) {
  final methods = {for (final entry in entries) entry.route.endpoint.method};
  if (methods.contains(HttpMethod.get)) methods.add(HttpMethod.head);
  return methods;
}

/// Whether [a] is more specific than [b]: at the first segment where they are different, [a] has a literal.
bool _moreSpecific(PathTemplate a, PathTemplate b) {
  for (var i = 0; i < a.segments.length && i < b.segments.length; i++) {
    // The loop keeps the index in the range of the list.
    // ignore: avoid-unsafe-collection-methods
    final (x, y) = (a.segments[i], b.segments[i]);
    if (x is LiteralSegment && y is ParameterSegment) return true;
    if (x is ParameterSegment && y is LiteralSegment) return false;
  }
  return false;
}

final class _Entry<D> {
  const _Entry(this.route, this.template);

  final Route<Object?, D> route;
  final PathTemplate template;
}

/// Collects the entries of a route table and the issues of its [routes].
final class _TableBuilder<D> {
  _TableBuilder(this.routes);

  final List<Route<Object?, D>> routes;
  final List<_Entry<D>> entries = [];
  final List<Issue> issues = [];

  /// The index of the first route with each name.
  final Map<String, int> _names = {};

  /// The indexes of the routes with each method and shape of path.
  final Map<String, List<int>> _shapes = {};

  /// Adds the [route] at [index]. Its name, its path and its method with the shape of its path must be unique.
  void add(int index, Route<Object?, D> route) {
    _checkName(index, route.endpoint.name);
    switch (PathTemplate.parse(route.endpoint.path)) {
      case Pass(value: final template):
        entries.add(_Entry(route, template));
        _checkShape(index, route.endpoint, template);
      case Fail(issues: final problems):
        issues.addAll([for (final problem in problems) _pathIssue(route.endpoint.name, problem)]);
    }
  }

  /// Adds an issue if a route before [index] has the same [name].
  void _checkName(int index, String name) {
    if (_names[name] case final first?) {
      // The index comes from this list, so it is always in the range.
      // ignore: avoid-unsafe-collection-methods
      _duplicate(first, 'name', '$name: the route ${routes[first].endpoint.routeKey} has the same name.');
    } else {
      _names[name] = index;
    }
  }

  /// Adds an issue if a route before [index] has the same method and shape of path, and versions that overlap.
  void _checkShape(int index, Endpoint<Object?> endpoint, PathTemplate template) {
    final same = _shapes.putIfAbsent('${endpoint.method.value} ${RouteTable._shapeOf(template)}', () => []);
    final versions = endpoint.versions;
    // The index comes from this list, so it is always in the range.
    // ignore: avoid-unsafe-collection-methods
    if (same.where((first) => routes[first].endpoint.versions.overlaps(versions)).firstOrNull case final first?) {
      // ignore: avoid-unsafe-collection-methods
      final other = routes[first].endpoint;
      final overlap = versions == .all && other.versions == .all ? '' : ', and versions that overlap';
      _duplicate(first, 'routeKey', '${endpoint.name}: the route ${other.name} has the same method and path$overlap.');
    } else {
      same.add(index);
    }
  }

  void _duplicate(int first, String by, String reason) => issues.add(
    Issue(
      DuplicateItem(first, by: by),
      source: .internal,
      hint: Because(reason),
    ),
  );

  /// Gives the [problem] of the path of the endpoint [name], with the name in its reason.
  static Issue _pathIssue(String name, Issue problem) {
    final reason = (problem.hint as Because?)?.reason ?? problem.code;
    return Issue(problem.kind, source: problem.source, received: problem.received, hint: Because('$name: $reason'));
  }
}
