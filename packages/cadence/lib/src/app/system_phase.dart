part of 'app.dart';

/// Gives the body of a `HEAD` response: no bytes, but the length of the `GET` body (RFC 9110, section 9.3.2).
///
/// The adapter writes that length to `Content-Length`. A stream of unknown length gives no length.
EncodedBody _headBody(EncodedBody body) {
  if (body.stream == null && (body.bytes?.isEmpty ?? true)) return body;
  return EncodedBody.stream(
    const Stream.empty(),
    length: body.length,
    contentType: body.contentType,
    contentEncoding: body.contentEncoding,
  );
}

/// Gives [result] with the work [afterResponse] in place of its own.
Handled _withAfterResponse(Handled result, Future<void> Function() afterResponse) => Handled(
  result.response,
  result.trace,
  effects: result.effects,
  streamed: result.streamed,
  afterResponse: afterResponse,
  socket: result.socket,
);

extension _SystemPhase<R, D> on App<R, D> {
  Future<Handled> _answer(RawRequest request, TraceRecorder trace) async {
    final gate = _Gate<R, D>.of(this, request, trace);
    if (_systemHalt(gate) ?? _earlyPreflight(gate) case final handled?) return handled;
    switch (_resolveVersion(gate)) {
      case Fail(:final issues):
        return gate.halt(.resolveVersion, .fail, issues, status: issues.status);
      case Pass(value: ResolvedVersion(:final path, :final version)):
        return _route(gate, _table.matches(path), version);
    }
  }

  /// Finds the route of the request in [matches], and runs it. Gives a `Handled` that refuses the method if no route
  /// takes it.
  Future<Handled> _route(_Gate<R, D> gate, RouteMatches<D> matches, ApiVersion version) async {
    final methods = matches.allowedMethods(version: version);
    if (_methodHalt(gate, matches, methods) case final handled?) return handled;
    final allow = [
      for (final allowed in {...methods, HttpMethod.options}) allowed.value,
    ];
    if (_optionsHalt(gate, methods, allow) case final handled?) return handled;
    return switch (matches.find(gate.request.method, version: version)) {
      RouteMatched(:final route, :final parameters) => await _matched(gate, route, (parameters, version)),
      RouteMethodNotAllowed() ||
      RouteNotFound() ||
      RouteNotInVersion() => gate.notAllowed(.isMethodAllowed, .no, allow),
    };
  }

  /// Gives a `Handled` if the service is not available, the URI is too long or the headers are too large.
  Handled? _systemHalt(_Gate<R, D> gate) {
    final (request, trace, limits) = (gate.request, gate.trace, security.limits);
    if (system.isServiceAvailable?.call() case Fail(:final issues)) {
      return gate.halt(.isServiceAvailable, .no, issues, status: 503);
    }
    trace.visit(.isServiceAvailable, .yes);
    if (_uriLength(request.uri) > limits.uriLength) {
      final bound = Bound(measure: .length, limit: limits.uriLength);
      return gate.halt(.isUriTooLong, .yes, Issues.single(TooLarge(bound), source: .path), status: 414);
    }
    trace.visit(.isUriTooLong, .no);
    if (request.headers.byteLength > limits.headerBytes) {
      final bound = Bound(measure: .bytes, limit: limits.headerBytes);
      return gate.halt(.areHeadersTooLarge, .yes, Issues.single(TooLarge(bound), source: .header), status: 431);
    }
    trace.visit(.areHeadersTooLarge, .no);
    return null;
  }

  /// Answers a preflight before the version resolution, with the methods of the path in each version.
  ///
  /// A browser sends a preflight with no version header, and with `Accept: */*`. A path with a dot segment does not
  /// get this answer. If the request is not such a preflight, gives `null`.
  Handled? _earlyPreflight(_Gate<R, D> gate) {
    if (gate.dotted || !_isPreflight(gate.request)) return null;
    final methods = _table.allowedMethods(versions.unversionedPath(gate.request.routePath));
    if (methods.isEmpty || methods.contains(HttpMethod.options)) return null;
    gate.trace
      ..visit(.routeMatched, .yes)
      ..visit(.isMethodOptions, .yes);
    return _preflight(gate.request, gate.trace, [
      for (final allowed in {...methods, HttpMethod.options}) allowed.value,
    ]);
  }

  /// Resolves the version of the request. If the app has more than one version, notes the version in the trace.
  Checked<ResolvedVersion> _resolveVersion(_Gate<R, D> gate) {
    final resolved = resolveVersionWith(versions, gate.accept, gate.request, now: clock.now());
    if (resolved case Pass(:final value) when !versions.isSingle) {
      gate.trace
        ..visit(.resolveVersion, .pass)
        ..note('version', {
          'version': '${value.version}',
          'source': ?value.source?.label,
          if (value.requested case final requested? when requested != value.version) 'requested': '$requested',
        });
    }
    return resolved;
  }

  /// Gives a `Handled` if the method is not known, or if no route has the path in the version.
  Handled? _methodHalt(_Gate<R, D> gate, RouteMatches<D> matches, Set<HttpMethod> methods) {
    final method = gate.request.method;
    if (!system.knownMethods.contains(method)) {
      return gate.halt(.isMethodImplemented, .no, Issues.single(NotImplemented(method.value)), status: 501);
    }
    gate.trace.visit(.isMethodImplemented, .yes);
    if (methods.isNotEmpty) {
      gate.trace.visit(.routeMatched, .yes);
      return null;
    }
    if (gate.dotted) {
      gate.trace.visit(.routeMatched, .no);
      return gate.refuseDotSegments();
    }
    final available = matches.availableIn(versions.known);
    final hint = available.isEmpty ? null : AvailableIn(available);
    return gate.halt(.routeMatched, .no, Issues.single(const NotFound('route'), hint: hint));
  }

  /// Answers an `OPTIONS` request that no route takes, and refuses a `TRACE` request if the system does not allow it.
  Handled? _optionsHalt(_Gate<R, D> gate, Set<HttpMethod> methods, List<String> allow) {
    final method = gate.request.method;
    if (method == HttpMethod.options && !methods.contains(HttpMethod.options)) {
      if (gate.dotted) return gate.refuseDotSegments();
      gate.trace.visit(.isMethodOptions, .yes);
      return _preflight(gate.request, gate.trace, allow);
    }
    gate.trace.visit(.isMethodOptions, .no);
    if (method == HttpMethod.trace && !system.allowTrace) return gate.notAllowed(.isMethodTrace, .yes, allow);
    gate.trace.visit(.isMethodTrace, .no);
    return null;
  }

  /// Runs the matched [route]: the checks of the route, the early rate limits, the interceptors and the engine.
  ///
  /// The [match] has the path parameters and the version of the request.
  Future<Handled> _matched(
    _Gate<R, D> gate,
    Route<Object?, D> route,
    (Map<String, String>, ApiVersion) match,
  ) async {
    if (_matchHalt(gate, route) case final handled?) return handled;
    _rates[gate.trace] = const _RateHeaders();
    if (await _earlyRateHalt(gate, route) case final handled?) return _withRates(gate.trace, handled);
    final (response, processed) = await _intercepted(gate, route, match);
    return _withRates(gate.trace, _interceptedHandled(gate.trace, response, processed));
  }

  /// Gives [handled] with the rate-limit headers of the request of the [trace].
  Handled _withRates(TraceRecorder trace, Handled handled) => switch (_rates[trace]) {
    final headers? => headers.apply(handled),
    null => handled,
  };

  /// Notes the route in the trace. Gives a `Handled` for a dot segment that the route refuses, or for a full server.
  Handled? _matchHalt(_Gate<R, D> gate, Route<Object?, D> route) {
    gate.trace
      ..recordRoute(endpoint: route.endpoint.name, template: route.endpoint.path)
      ..visit(.isMethodAllowed, .yes);
    if (gate.dotted) {
      if (!route.allowDotSegments) return gate.refuseDotSegments();
      gate.trace.visit(.hasDotSegments, .skipped);
    }
    final issues = _shed(route, gate.trace);
    if (issues == null) return null;
    final wait = security.limits.inFlightRetryAfter;
    return gate
        .halt(.isOverloaded, .yes, issues, status: 503)
        .withHeader('retry-after', '${wholeSeconds(wait)}', replace: true);
  }

  /// Applies the rate limits that the engine checks before the interceptors. If a limit refuses, gives a `Handled`.
  Future<Handled?> _earlyRateHalt(_Gate<R, D> gate, Route<Object?, D> route) async {
    final (request, endpoint) = (gate.request, route.endpoint);
    final limits = rateLimits.of(endpoint).where(checksEarly).toList();
    final checks = rateLimitChecks(limits, app: rateLimits, endpoint: endpoint, request: request);
    final slots = concurrentBuckets(limits, app: rateLimits, endpoint: endpoint, request: request);
    return switch (await _rateLimit(checks, request, gate.trace, declared: limits.isNotEmpty, slots: slots)) {
      (final issues, final answer) => gate.halt(.isRateLimited, answer, issues),
      null => null,
    };
  }

  /// Runs the interceptors around the engine. Gives the response, and the `Handled` of the engine if it ran.
  Future<(RawResponse, Handled?)> _intercepted(
    _Gate<R, D> gate,
    Route<Object?, D> route,
    (Map<String, String>, ApiVersion) match,
  ) async {
    Handled? processed;
    Future<RawResponse> engine(Exchange<R> exchange) async {
      final handled = await _process(exchange, route, gate.accept);
      processed = handled;
      return handled.response;
    }

    final exchange = Exchange<R>(
      request: gate.request,
      endpoint: route.endpoint,
      pathParameters: match.$1,
      root: root,
      trace: gate.trace,
      version: match.$2,
    );
    return (await _intercept(exchange, 0, engine), processed);
  }

  /// Runs the interceptor at [index] around the rest of the request. After the last interceptor, runs [engine].
  ///
  /// Each interceptor gets a `next` function that it can call one time. A second call throws a `StateError`, and the
  /// safety net gives a `500`.
  Future<RawResponse> _intercept(Exchange<R> exchange, int index, Next<R> engine) async {
    if (index == interceptors.length) return engine(exchange);
    // The check above keeps the index in the range of the list.
    // ignore: avoid-unsafe-collection-methods
    final interceptor = interceptors[index];
    final startedAt = exchange.trace.elapsed;
    var calledNext = false;
    var swappedRoot = false;
    final response = await interceptor.intercept(exchange, (next) {
      if (calledNext) throw StateError('The interceptor ${interceptor.runtimeType} called next two times.');
      calledNext = true;
      swappedRoot = !identical(next.root, exchange.root);
      return _intercept(next, index + 1, engine);
    });
    exchange.trace.interceptor(
      '${interceptor.runtimeType}',
      startedAt,
      swappedRoot: swappedRoot,
      calledNext: calledNext,
    );
    return response;
  }
}

/// Gives the length of the path and the query of [uri], as the request line has them.
int _uriLength(Uri uri) => uri.path.length + (uri.hasQuery ? uri.query.length + 1 : 0);

/// Gives the `Handled` of a request that ran through the interceptors.
///
/// If the engine did not run, an interceptor answered. If an interceptor replaced the response, the work settled, so
/// the after-response work and the effects stay.
Handled _interceptedHandled(TraceRecorder trace, RawResponse response, Handled? processed) {
  switch (processed) {
    case null:
      trace.visit(.intercepted, .yes);
      return Handled(response, trace.finish(status: response.status, terminalNode: .intercepted));
    case final handled when identical(handled.response, response):
      return handled;
    case final handled:
      return Handled(
        response,
        trace.finish(status: response.status, terminalNode: handled.trace.terminalNode),
        afterResponse: handled.afterResponse,
        effects: handled.effects,
        socket: handled.socket,
      );
  }
}
