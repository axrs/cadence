part of 'route_table.dart';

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
