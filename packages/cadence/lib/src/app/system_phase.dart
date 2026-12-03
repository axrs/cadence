part of 'app.dart';

/// Gives the name of the first header of [headers] that a server cannot send, or `null`.
///
/// The name must be a token of RFC 9110. The value must have only visible ASCII, the space and the tab. For a
/// file name that is not ASCII, use `filename*` of RFC 8187 in `Content-Disposition`.
String? _unsafeHeader(Headers headers) {
  for (final MapEntry(:key, :value) in headers.entries) {
    if (!_token.hasMatch(key) || !_fieldValue.hasMatch(value)) return key;
  }
  return null;
}

final _token = RegExp(r"^[!#$%&'*+\-.^_`|~0-9A-Za-z]+$");

final _fieldValue = RegExp(r'^[\x20-\x7E\t]*$');

/// The text of [value]. If `toString` throws, gives a text with the type of [value].
String _text(Object value) {
  try {
    return value.toString();
  } on Object {
    return 'a ${value.runtimeType} that has no text';
  }
}

/// The access issues of [identity] for [access]: the scopes that it does not have, and a kind of credential that
/// the endpoint does not accept.
/// Gives `Access.freshAuth` if the authentication of [identity] is older than it, or has no time. Else `null`.
///
/// The caller must authenticate again (RFC 9470). The engine checks this before the scopes, because a newer
/// credential can also have other scopes.
Duration? _stale(Access access, Identity identity) {
  final maxAge = access.freshAuth;
  if (maxAge == null) return null;
  final at = identity.authenticatedAt;
  if (at == null || DateTime.now().toUtc().difference(at) > maxAge) return maxAge;
  return null;
}

List<Issue> _deniedAccess(Access access, Identity identity) => [
  if (!identity.scopes.containsAll(access.scopes))
    Issue(InsufficientScope([...access.scopes]..sort(), [...identity.scopes]..sort())),
  if (access.credentials.isNotEmpty && !access.credentials.contains(identity.kind))
    Issue(Forbidden(reason: 'credential_${identity.kind.name}')),
];

/// The steps of the SYSTEM and REQUEST phases of [App]: the trace, the logs and the checks before the route.
/// Gives the metric of the [settled] effect with the [outcome].
Metric _effectMetric(SettledEffect settled, String outcome) {
  final type = switch (settled.effect) {
    Analytics(:final event) => '${event.runtimeType}',
    final effect => '${effect.runtimeType}',
  };
  final mode = settled.eager ? 'eager' : (settled.delivery?.name ?? 'none');
  return StandardMetrics.effect(type: type, mode: mode, outcome: outcome);
}

/// Gives the [trace] with a note `issues.undeclared` for each of the [codes].
DecisionTrace _withUndeclaredNotes(DecisionTrace trace, Set<String> codes) => DecisionTrace(
  requestId: trace.requestId,
  traceId: trace.traceId,
  parentSpanId: trace.parentSpanId,
  span: trace.span,
  startedAt: trace.startedAt,
  duration: trace.duration,
  status: trace.status,
  terminalNode: trace.terminalNode,
  endpoint: trace.endpoint,
  routeTemplate: trace.routeTemplate,
  workId: trace.workId,
  droppedSteps: trace.droppedSteps,
  steps: [
    ...trace.steps,
    for (final code in codes) NoteRecorded(trace.duration, StandardMetrics.undeclaredNote, code),
  ],
);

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
);

extension _SystemPhase<R, D> on App<R, D> {
  /// Gives [result] with one more step after the response: the app keeps the trace in `Observability.traces`.
  ///
  /// If the policy has no store, or if its rules do not keep the trace, gives [result]. If the trace is not JSON or
  /// the store fails, the app drops the trace. This method does not throw.
  Handled _keepTrace(RawRequest request, Handled result) {
    final TracePolicy(:store, :keep) = observability.traces;
    if (store == null || keep == null || !_keeps(keep, request, result)) return result;
    final after = result.afterResponse;
    return _withAfterResponse(result, () async {
      if (after != null) await after();
      await _saveTrace(store, result.trace);
    });
  }

  /// Whether the rules of [keep] keep the trace of [result]. If the rules throw, the app does not keep the trace.
  static bool _keeps(TraceSampling keep, RawRequest request, Handled result) {
    try {
      return keep.keeps(result.trace, request);
    } on Object {
      return false;
    }
  }

  /// Saves the [trace] in the [store], with the redaction of the app. A trace store must not stop the work after
  /// the response, so a failure drops the trace.
  Future<void> _saveTrace(TraceStore store, DecisionTrace trace) async {
    try {
      if (StoredTrace.of(trace, redaction: observability.redaction) case Pass(:final value)) await store.save(value);
    } on Object {
      // Drop the trace.
    }
  }

  /// Gives the standard metrics of [result] to `Observability.metrics`, and its spans to `Observability.spans`.
  /// Returns [result].
  ///
  /// If [result] has work after the response, the returned result measures each delivery of an effect after that
  /// work. A method that is not in `SystemPolicy.knownMethods` is `_OTHER` in each metric and span. This method does
  /// not throw. If the export throws, the app drops the measurement.
  Handled _measure(RawRequest request, Handled result) {
    // A client can send any method. A method that the app does not know is `_OTHER` in the metrics and the spans, as
    // the semantic conventions of OpenTelemetry say. Else each new method makes a new metric and a new span name.
    final method = system.knownMethods.contains(request.method) ? request.method.value : StandardMetrics.otherMethod;
    _recordSpans(result.trace, method);
    _recordMetrics(result, method);
    final after = result.afterResponse;
    if (after == null || result.effects.isEmpty) return result;
    return _withAfterResponse(result, () async {
      await after();
      for (final settled in result.effects) {
        if (settled.status case .delivered || .failed) _recordMetric(_effectMetric(settled, settled.status.name));
      }
    });
  }

  /// Gives the spans of the [trace] to `Observability.spans`. A span must not change the response, so a failure
  /// drops the spans.
  void _recordSpans(DecisionTrace trace, String method) {
    try {
      final spans = observability.spans;
      for (final span in requestSpans(trace, method, namespace: namespace)) {
        spans.record(span);
      }
    } on Object {
      // Drop the spans.
    }
  }

  /// Gives the standard metrics of the request and of each effect of [result] to `Observability.metrics`.
  void _recordMetrics(Handled result, String method) {
    try {
      StandardMetrics.ofRequest(result.trace, method, namespace: namespace).forEach(_recordMetric);
      for (final settled in result.effects) {
        _recordMetric(_effectMetric(settled, settled.status == .discarded ? 'dropped' : 'recorded'));
      }
    } on Object {
      // Drop the measurements. A metric must not change the response.
    }
  }

  /// Gives the [metric] to `Observability.metrics`. A metric must not change the response, so a failure drops it.
  void _recordMetric(Metric metric) {
    try {
      observability.metrics.record(metric);
    } on Object {
      // Drop the measurement.
    }
  }

  /// Reads the span of the caller from the W3C `traceparent` header of [request], or gives `null`.
  ///
  /// The header wins over the trace id of the adapter, for example the X-Ray id on AWS Lambda. Thus the server span
  /// joins the trace of the caller. A header that is not correct gives `null`.
  ///
  /// The result keeps the `tracestate` header of [request], if the header is correct.
  SpanContext? _parentSpan(RawRequest request) {
    try {
      return SpanContext.parse(request.header('traceparent'), tracestate: request.header('tracestate'));
    } on Object {
      // The safety net cannot see this step. Use the trace id of the adapter.
      return null;
    }
  }

  /// Gives [request] with the request id of its header `X-Request-Id`, if [SystemPolicy.trustRequestIdHeader] is
  /// `true` and the id agrees with [SystemPolicy.requestIdPattern]. Otherwise gives [request].
  RawRequest _withRequestId(RawRequest request) {
    if (!system.trustRequestIdHeader) return request;
    try {
      final id = request.header('x-request-id')?.trim();
      if (id == null || !SystemPolicy.requestIdPattern.hasMatch(id) || id == request.meta.requestId) return request;
      return request.copyWith(meta: request.meta.withRequestId(id));
    } on Object {
      // The safety net cannot see this step. Keep the request as it is.
      return request;
    }
  }

  /// Adds the version headers of [versions] to [headers].
  ///
  /// - If the engine found the version of the request, the header [VersionPolicy.echoHeader] gives it. The note
  ///   `version` of the [trace] has the version.
  /// - Each name of [VersionPolicy.varyHeaders] is in `Vary`, also for a problem. A cache must keep a different
  ///   response for each version.
  Headers _versionHeaders(Headers headers, DecisionTrace trace) {
    var result = headers;
    if (versions.echoHeader case final name?) {
      for (final step in trace.steps) {
        if (step case NoteRecorded(key: 'version', value: {'version': final String version})) {
          result = result.set(name, version);
        }
      }
    }
    return _addVary(result, versions.varyHeaders);
  }

  /// Records the note `deprecated_used` for each deprecated field in [parts], and for the [version] if it is
  /// deprecated. Each note has the name of the [endpoint].
  void _noteDeprecations(
    Endpoint<Object?> endpoint,
    TraceRecorder trace,
    RequestParts parts, {
    required ApiVersion version,
  }) {
    final description = _deprecatable.putIfAbsent(endpoint.name, () {
      final described = endpoint.incoming.describe();
      return hasDeprecatedField(described) ? described : null;
    });
    final uses = [
      if (versions.infoOf(version) case VersionInfo(:final deprecated?, :final sunset, :final migrationGuide))
        DeprecatedUse(version: version, since: deprecated, sunset: sunset, link: migrationGuide),
      if (description != null) ...deprecatedFields(description, parts),
    ];
    for (final use in uses) {
      trace.note('deprecated_used', {'endpoint': endpoint.name, ...use.toData()});
    }
  }

  /// The deprecated uses of a request: its version, if the version is deprecated, and each deprecated field in the
  /// notes `deprecated_used` of the [trace].
  ///
  /// A retired version is also a use. Thus its `410` has the `Sunset` and the `Link` to the migration guide.
  List<DeprecatedUse> _deprecatedUses(DecisionTrace trace) => [for (final step in trace.steps) ..._usesOf(step)];

  /// Gives the deprecated uses of one [step] of a trace: a retired version, a deprecated version, or a deprecated
  /// field.
  List<DeprecatedUse> _usesOf(TraceStep step) => switch (step) {
    NodeVisited(node: Node.resolveVersion, :final issues?) => [
      for (final issue in issues)
        if (issue.kind case VersionRetired(:final version))
          if (versions.infoOf(version) case final info?) _versionUse(info, version: version),
    ],
    NoteRecorded(key: 'version', value: {'version': final String text}) => [
      for (final info in versions.versions)
        if ('${info.version}' == text && info.deprecated != null) _versionUse(info, version: info.version),
    ],
    NoteRecorded(key: 'deprecated_used', value: {'field': final String field} && final data) => [
      DeprecatedUse(field: field, since: parseIsoDate(data['since']), sunset: parseIsoDate(data['sunset'])),
    ],
    // The loop reads only some notes of the trace. Each other step has no use.
    // ignore: avoid-wildcard-cases-with-sealed-classes
    _ => const [],
  };

  /// Gives the use of the [version] with its [info]. A retired version with no deprecation date uses its sunset.
  static DeprecatedUse _versionUse(VersionInfo info, {required ApiVersion version}) => DeprecatedUse(
    version: version,
    since: info.deprecated ?? info.sunset,
    sunset: info.sunset,
    link: info.migrationGuide,
  );

  /// The post steps for each response: the header `X-Request-Id`, the security headers, `no-store` for an
  /// authenticated caller, the version headers, and no body for `HEAD`.
  Handled _post(RawRequest request, Handled handled) {
    final response = handled.response;
    return Handled(
      RawResponse(
        status: response.status,
        headers: _postHeaders(request, handled),
        body: request.method == HttpMethod.head ? _headBody(response.body) : response.body,
      ),
      handled.trace,
      afterResponse: handled.afterResponse,
      effects: handled.effects,
    );
  }

  /// Gives the headers of the response after the post steps.
  Headers _postHeaders(RawRequest request, Handled handled) {
    var headers = _securityHeaders(request, handled.response);
    headers = _cacheControl(headers, handled.response.status, handled.trace);
    headers = _versionHeaders(headers, handled.trace);
    if (!_isPreflight(request)) {
      headers = _corsHeaders(request, headers);
    } else if (headers.first('access-control-allow-origin') == null) {
      // A route with its own `OPTIONS` endpoint answered the preflight. Add the preflight headers to its answer.
      headers = _routePreflightHeaders(request, headers);
    }
    headers = deprecationHeaders(headers, _deprecatedUses(handled.trace), now: clock.now());
    return languages.isEmpty ? headers : _addVary(headers, const ['Accept-Language']);
  }

  /// Gives the headers of the [response] with `X-Request-Id` and the security headers.
  ///
  /// An HTML page gets the HTML policy. The route can add sources to it, but it cannot remove a source.
  Headers _securityHeaders(RawRequest request, RawResponse response) {
    final secure = security.headers;
    var headers = response.headers.set('x-request-id', request.meta.requestId).resetAll(SecureHeaders.removed);
    headers = headers.setAll(SecureHeaders.values);
    if (response.body.contentType?.toLowerCase().startsWith('text/html') ?? false) {
      final routePolicy = response.headers.first('content-security-policy');
      headers = headers.set('Content-Security-Policy', SecureHeaders.htmlPolicyWith(routePolicy));
    }
    if (secure.hstsFor(request.uri)) headers = headers.set('Strict-Transport-Security', secure.hstsValue);
    return headers;
  }

  /// Compares the issues of a problem response with the issues that its endpoint documents.
  ///
  /// For each code that the endpoint does not document, the trace gets the note `issues.undeclared`, and the
  /// metric `cadence.issues.undeclared` counts it. The app writes one `warn` log for each endpoint and code. The
  /// response does not change. The internal issues, the `429` issues of the limits of the app, and the responses
  /// `500` and `503` and of an interceptor are not compared.
  Handled _undeclared(RawRequest request, Handled handled) {
    final trace = handled.trace;
    final codes = _undeclaredCodes(trace);
    if (codes.isEmpty) return handled;
    for (final code in codes) {
      if (!_undeclaredWarned.add('${trace.endpoint} $code')) continue;
      _logger.warn(
        'An endpoint gave an issue that it does not declare. Add the kind to its issues.',
        fields: {'requestId': request.meta.requestId, 'endpoint': trace.endpoint, 'code': code},
      );
    }
    return Handled(
      handled.response,
      _withUndeclaredNotes(trace, codes),
      afterResponse: handled.afterResponse,
      effects: handled.effects,
      streamed: handled.streamed,
    );
  }

  /// Gives the codes of the [trace] that its endpoint does not document. A response with no endpoint, a success,
  /// a `500`, a `503` or the response of an interceptor has none.
  Set<String> _undeclaredCodes(DecisionTrace trace) {
    final status = trace.status;
    if (status < 400 || status == 500 || status == 503 || trace.terminalNode == .intercepted) return const {};
    final documented = _documentedCodes[trace.endpoint];
    if (documented == null) return const {};
    final limits = {RateLimited.info.code, QuotaExceeded.info.code};
    return {
      for (final issue in trace.terminalIssues)
        if (issue.kind.visibility != .internal && !documented.contains(issue.code) && !limits.contains(issue.code))
          issue.code,
    };
  }

  /// Gives the `500` response for an exception, records it in the [trace], and writes it to the log.
  Handled _safetyNet(RawRequest request, TraceRecorder trace, Object error, {required StackTrace stackTrace}) {
    _logThrown(request, error, stackTrace);
    final issues = Issues.single(Unexpected(error, stackTrace));
    trace
      ..safetyNet(error, stackTrace)
      ..visit(.safetyNet, .fail, issues: issues);
    return _reject(request, trace, issues, at: .safetyNet, accept: .any);
  }

  /// Writes an exception to the log as an error. The redaction pass of the logger applies to the message.
  void _logThrown(RawRequest request, Object error, StackTrace stackTrace, {bool afterResponse = false}) {
    _requestLogger(request).error(
      'The code threw an exception. Return failures as values.',
      fields: {
        'handler.threw': true,
        if (afterResponse) 'afterResponse': true,
        'errorType': error.runtimeType.toString(),
        'error': _text(error),
        'stackHash': SafetyNet.hashOf(stackTrace),
        'stackTrace': _text(stackTrace),
      },
    );
  }

  /// The logger of [request]. Each record has the fields of the request.
  ///
  /// The fields are `requestId`, `traceId`, `method` and `path`. If you give the [endpoint], the fields also have
  /// `routeTemplate` and `endpoint`. If you give the [version], the fields also have `version`. A field with no
  /// value is not in the record. If the URI of the request throws, the record has no `path`. This method does not
  /// throw.
  Logger _requestLogger(RawRequest request, {Endpoint<Object?>? endpoint, ApiVersion? version}) {
    String? path;
    try {
      path = request.uri.path;
    } on Object {
      path = null;
    }
    return _logger.child({
      'requestId': request.meta.requestId,
      'traceId': ?request.meta.traceId,
      'method': request.method.value,
      'path': ?path,
      'routeTemplate': ?endpoint?.path,
      'endpoint': ?endpoint?.name,
      'version': ?version?.toString(),
    });
  }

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

  /// The `is_authorized` node. Gives a `Fail` with the issues for `401` or `403`, or a `Pass` with the identity of
  /// the caller. The identity is `null` for an anonymous caller. The second value is the `WWW-Authenticate` values
  /// of the authenticator.
  ///
  /// The node records its answer, except a `fail`. The caller records the `fail` with the issues. If the
  /// authenticator refused a credential with `AuthenticationInvalid`, the trace gets the note `auth.reason`.
  /// Checks a write from another site (see `CrossSiteWrites`).
  ///
  /// Gives `null` if the check does not apply to the [request] and the [route]. Else gives a record with the issue,
  /// or with `null` if the request passes.
  (Issue?,)? _crossSite(RawRequest request, Route<Object?, D> route) {
    final endpoint = route.endpoint;
    if (const {'GET', 'HEAD', 'OPTIONS', 'TRACE'}.contains(request.method.value)) return null;
    if (endpoint.authentication == .none || security.crossSite.exempt.contains(endpoint.name)) return null;
    final reads = route.authenticator ?? authenticator;
    // An authenticator can also implement `ReadsCookies`. The check is not always false.
    // ignore: avoid-unrelated-type-assertions
    if (reads case ReadsCookies(readsCookies: true)) return (security.crossSite.check(request, cors: security.cors),);
    return null;
  }

  Future<(Checked<Identity?>, List<String>)> _authorize(
    RawRequest request,
    TraceRecorder trace, {
    required Route<Object?, D> route,
    required D deps,
  }) async {
    final endpoint = route.endpoint;
    if (endpoint.authentication == .none) {
      trace.visit(.isAuthorized, .skipped);
      return (const Pass<Identity?>(null), const <String>[]);
    }
    final outcome = await (route.authenticator ?? authenticator).authenticate(request, deps);
    switch (outcome) {
      case Refused(:final issues, :final challenges):
        for (final issue in issues) {
          if (issue.kind case AuthenticationInvalid(:final reason)) trace.note('auth.reason', reason);
        }
        return (Fail<Identity?>(issues), challenges);
      case Anonymous(:final challenges) when endpoint.authentication == .required:
        return (Fail<Identity?>(Issues.single(const AuthenticationRequired())), challenges);
      case Anonymous():
        trace.visit(.isAuthorized, .pass);
        return (const Pass<Identity?>(null), const <String>[]);
      case Authenticated(:final identity):
        return _checkAccess(endpoint, trace, identity);
    }
  }

  /// Checks that the [identity] is fresh enough and has the access of the [endpoint].
  ///
  /// A stale identity gives `InsufficientUserAuthentication` with a challenge that has the maximum age.
  (Checked<Identity?>, List<String>) _checkAccess(Endpoint<Object?> endpoint, TraceRecorder trace, Identity identity) {
    if (_stale(endpoint.access, identity) case final maxAge?) {
      trace.note('auth.reason', 'stale');
      return (
        Fail<Identity?>(Issues.single(InsufficientUserAuthentication(maxAge))),
        ['Bearer error="insufficient_user_authentication", max_age=${maxAge.inSeconds}'],
      );
    }
    final denied = _deniedAccess(endpoint.access, identity);
    if (Issues.tryOf(denied) case final found?) return (Fail<Identity?>(found), const <String>[]);
    trace
      ..note('auth.subject', identity.subject)
      ..visit(.isAuthorized, .pass);
    return (Pass<Identity?>(identity), const <String>[]);
  }

  /// Writes the `ContractViolation` of a payload that the app sent with `OutgoingPolicy.logAndSend` to the log, as
  /// an error. The trace gets the note `contract.logged` with the name of the contract.
  ///
  /// The log has the codes and the pointers of the causes, but not the values.
  /// Writes the [issues] of a stream that ended with a problem item to the log, as an error.
  ///
  /// The status of the response is sent already, so the log is the only record of the failure.
  void _logStreamFailed(Issues issues, RawRequest request, Endpoint<Object?> endpoint) {
    _requestLogger(request, endpoint: endpoint).error(
      'The stream ended with a problem item.',
      fields: {
        'issues': [for (final issue in issues) '$issue'],
      },
    );
  }

  void _logSent(RawRequest request, TraceRecorder trace, Issues logged, {required Endpoint<Object?> endpoint}) {
    final violation = logged.first;
    final contract = (violation.kind as ContractViolation).contract;
    trace.note('contract.logged', contract);
    _requestLogger(
      request,
      endpoint: endpoint,
    ).error(
      'The response does not agree with its contract. The app sent it.',
      fields: {
        'contract': contract,
        'causes': [for (final cause in violation.causes ?? const <Issue>[]) '$cause'],
      },
    );
  }

  /// Gives the feature flags of the request: the current snapshot of [flags], for the caller and the [endpoint].
  ///
  /// If the source fails, each flag has its fallback, and the app logs a warning. The request does not fail.
  Future<RequestFlags> _requestFlags(
    RawRequest request,
    TraceRecorder trace, {
    required Identity? identity,
    required Endpoint<Object?> endpoint,
  }) async {
    final context = FlagContext(
      subject: identity?.subject,
      tenant: identity?.tenant,
      endpoint: endpoint.name,
      requestId: request.meta.requestId,
    );
    final source = flags;
    final snapshot = source == null ? FlagSnapshot.empty : await _snapshotOf(source, request);
    return RequestFlags(snapshot, context, note: trace.note);
  }

  /// Reads the current snapshot of the [source]. If the source fails, gives the empty snapshot and logs a warning.
  Future<FlagSnapshot> _snapshotOf(FlagSource source, RawRequest request) async {
    Checked<FlagSnapshot> read;
    try {
      read = await source.read();
    } on Object catch (error, stackTrace) {
      read = Fail(Issues.single(Unexpected(error, stackTrace)));
    }
    if (read case Pass(:final value)) return value;
    _logger.warn('flags.read_failed', fields: {'requestId': request.meta.requestId, 'issues': '${read.issuesOrNull}'});
    return FlagSnapshot.empty;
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
      );
  }
}

/// The request, the trace and the accepted media types of one request in the SYSTEM and REQUEST phases.
///
/// Each step uses it to stop the request with a problem.
final class _Gate<R, D> {
  _Gate(this.app, this.request, this.trace, {required this.accept, required this.dotted});

  /// Makes the gate of [request]. The check of the dot segments runs after the router, so that it can read the flag
  /// of the route.
  factory _Gate.of(App<R, D> app, RawRequest request, TraceRecorder trace) => _Gate(
    app,
    request,
    trace,
    accept: AcceptHeader.parse(request.header('accept')),
    dotted: !app.security.limits.allowDotSegments && hasDotSegment(request.uri.path),
  );

  final App<R, D> app;
  final RawRequest request;
  final TraceRecorder trace;
  final AcceptHeader accept;

  /// Whether the path has a dot segment that the app does not allow.
  final bool dotted;

  /// Notes [node] and [answer] in the trace, and gives the problem response of [issues].
  Handled halt(Node node, Answer answer, Issues issues, {int? status, List<String> challenges = const []}) {
    trace.visit(node, answer, issues: issues);
    return app._reject(request, trace, issues, at: node, accept: accept, status: status, challenges: challenges);
  }

  /// Refuses a path with a dot segment.
  Handled refuseDotSegments() => halt(
    .hasDotSegments,
    .yes,
    Issues.single(
      const Malformed('path'),
      source: .path,
      hint: const Because('A segment of the path has only dots, for example "..".'),
    ),
    status: 400,
  );

  /// Refuses the method of the request, with the methods in [allow].
  Handled notAllowed(Node node, Answer answer, List<String> allow) {
    if (dotted) return refuseDotSegments();
    final handled = halt(node, answer, Issues.single(MethodNotAllowed(request.method.value, allow)), status: 405);
    return handled.withHeader('allow', allow.join(', '));
  }
}
