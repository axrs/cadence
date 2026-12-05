part of 'app.dart';

/// Adds each of [names] to the `Vary` of [headers], if `Vary` does not have it. Each name gets its own `Vary`.
///
/// The method reads `Vary` one time for all [names], and makes one copy of [headers].
Headers _addVary(Headers headers, Iterable<String> names) {
  final varied = {for (final value in headers.values('vary')) ..._varyParts(value)};
  final added = <String>[];
  for (final name in names) {
    if (varied.contains(name.toLowerCase())) continue;
    added.add(name);
    varied.addAll(_varyParts(name));
  }
  return added.isEmpty ? headers : headers.addAll(Headers.of({'vary': added}));
}

/// The names in the `Vary` [value], in lower case.
Iterable<String> _varyParts(String value) => value.split(',').map((part) => part.trim().toLowerCase());

/// The steps of [App] that write the CORS headers, the cache headers and `Vary`.
extension _CorsHeaders<R, D> on App<R, D> {
  /// Gives the `204` of an `OPTIONS` request with the [allow] methods. A CORS preflight also gets the CORS headers, if
  /// the policy allows its origin.
  Handled _preflight(RawRequest request, TraceRecorder trace, List<String> allow) {
    var headers = const Headers.empty().add('allow', allow.join(', '));
    if (_isPreflight(request)) {
      final origin = request.header('origin')!;
      final allowed = security.cors!.allows(origin);
      trace.note('cors.preflight', allowed ? 'allowed' : 'refused');
      if (allowed) headers = _preflightHeaders(headers, origin, allow);
    }
    final response = RawResponse(status: 204, headers: headers);
    return Handled(response, trace.finish(status: 204, terminalNode: .isMethodOptions));
  }

  /// Whether [request] is a CORS preflight, and the app has CORS: an `OPTIONS` request with the headers `Origin`
  /// and `Access-Control-Request-Method`.
  bool _isPreflight(RawRequest request) =>
      security.cors != null &&
      request.method == HttpMethod.options &&
      request.header('origin') != null &&
      request.header('access-control-request-method') != null;

  /// The value of `Access-Control-Allow-Origin` for the allowed [origin]: `*` if each origin can call the app with
  /// no credentials, else the [origin].
  String _allowOrigin(Cors cors, String origin) => cors.anyOrigin && !cors.credentials ? '*' : origin;

  /// Adds the headers of the answer to an allowed preflight from [origin] to [headers].
  ///
  /// The allowed methods are the methods of the route, [allow]. The allowed headers are the headers of the CORS
  /// settings and the request headers that choose the version.
  Headers _preflightHeaders(Headers headers, String origin, List<String> allow) {
    final cors = security.cors!;
    var result = headers.setAll({
      'access-control-allow-origin': _allowOrigin(cors, origin),
      'access-control-allow-methods': allow.join(', '),
      'access-control-allow-headers': _preflightAllowHeaders,
      'access-control-max-age': '${cors.maxAge.inSeconds}',
    });
    if (cors.credentials) result = result.set('access-control-allow-credentials', 'true');
    return _addVary(result, const ['Origin', 'Access-Control-Request-Method', 'Access-Control-Request-Headers']);
  }

  /// Adds the headers of an allowed preflight to [headers], the answer of a route with its own `OPTIONS` endpoint.
  ///
  /// The allowed methods are the methods of the path in each version. If the policy does not allow the origin, the
  /// headers do not change, and the browser refuses the request.
  Headers _routePreflightHeaders(RawRequest request, Headers headers) {
    final origin = request.header('origin')!;
    if (!security.cors!.allows(origin)) return headers;
    final methods = _table.allowedMethods(versions.unversionedPath(request.routePath));
    return _preflightHeaders(headers, origin, [
      for (final allowed in {...methods, HttpMethod.options}) allowed.value,
    ]);
  }

  /// Adds the CORS headers of a response that is not a preflight to [headers].
  ///
  /// If the app has CORS, and the `Origin` of [request] is allowed, the response gets `Access-Control-Allow-Origin`
  /// and `Access-Control-Expose-Headers`. The exposed headers have the version header. If the value of
  /// `Access-Control-Allow-Origin` depends on the origin, the response gets `Vary: Origin`.
  Headers _corsHeaders(RawRequest request, Headers headers) {
    final cors = security.cors;
    if (cors == null) return headers;
    var result = cors.anyOrigin && !cors.credentials ? headers : _addVary(headers, const ['Origin']);
    final origin = request.header('origin');
    if (origin == null || !cors.allows(origin)) return result;
    result = result
        .set('access-control-allow-origin', _allowOrigin(cors, origin))
        .set('access-control-expose-headers', _exposedHeaders);
    if (cors.credentials) result = result.set('access-control-allow-credentials', 'true');
    return result;
  }

  /// Sets `Cache-Control` in [headers] for a response with the [status].
  ///
  /// - A `2xx` or `304` response of an endpoint with a cache policy gets the policy. If the engine authenticated
  ///   the caller (the note `auth.subject`), only a private policy applies. A public policy then gives `no-store`.
  ///   A response that sets a cookie has the same rule.
  /// - Each other response to an authenticated caller gets `no-store`.
  /// - Each other response that sets a cookie gets `no-store`, if the handler gave no `Cache-Control`.
  /// - Each other response keeps the `Cache-Control` of the handler.
  Headers _cacheControl(Headers headers, int status, DecisionTrace trace) {
    final authenticated = trace.steps.any((step) => step is NoteRecorded && step.key == 'auth.subject');
    final setsCookie = headers.contains('set-cookie');
    final policy = _caches[trace.endpoint];
    if (policy != null && (StatusClass.of(status) == .success || status == 304)) {
      if (!(authenticated || setsCookie) || policy.scope == .private) {
        return headers.set('Cache-Control', policy.headerValue!);
      }
    }
    if (authenticated || (setsCookie && !headers.contains('cache-control'))) {
      return headers.set('Cache-Control', 'no-store');
    }
    return headers;
  }
}
