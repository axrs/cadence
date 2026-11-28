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
extension _SystemPhase<R, D> on App<R, D> {
  /// Gives [result] with one more step after the response: the app keeps the trace in `Observability.traces`.
  ///
  /// If the policy has no store, or if its rules do not keep the trace, gives [result]. If the trace is not JSON or
  /// the store fails, the app drops the trace. This method does not throw.
  Handled _keepTrace(RawRequest request, Handled result) {
    final TracePolicy(:store, :keep) = observability.traces;
    if (store == null || keep == null) return result;
    try {
      if (!keep.keeps(result.trace, request)) return result;
    } on Object {
      return result;
    }
    final after = result.afterResponse;
    return Handled(
      result.response,
      result.trace,
      effects: result.effects,
      streamed: result.streamed,
      afterResponse: () async {
        if (after != null) await after();
        try {
          if (StoredTrace.of(result.trace, redaction: observability.redaction) case Pass(:final value)) {
            await store.save(value);
          }
        } on Object {
          // Drop the trace. A trace store must not stop the work after the response.
        }
      },
    );
  }

  /// Gives the standard metrics of [result] to `Observability.metrics`, and its spans to `Observability.spans`.
  /// Returns [result].
  ///
  /// If [result] has work after the response, the returned result measures each delivery of an effect after that
  /// work. A method that is not in `SystemPolicy.knownMethods` is `_OTHER` in each metric and span. This method does
  /// not throw. If the export throws, the app drops the measurement.
  Handled _measure(RawRequest request, Handled result) {
    final export = observability.metrics;
    void record(Metric metric) {
      try {
        export.record(metric);
      } on Object {
        // Drop the measurement. A metric must not change the response.
      }
    }

    String typeOf(SettledEffect settled) => switch (settled.effect) {
      Analytics(:final event) => '${event.runtimeType}',
      final effect => '${effect.runtimeType}',
    };
    String modeOf(SettledEffect settled) => settled.eager ? 'eager' : (settled.delivery?.name ?? 'none');
    // A client can send any method. A method that the app does not know is `_OTHER` in the metrics and the spans, as
    // the semantic conventions of OpenTelemetry say. Else each new method makes a new metric and a new span name.
    final method = system.knownMethods.contains(request.method) ? request.method.value : StandardMetrics.otherMethod;
    try {
      final spans = observability.spans;
      for (final span in requestSpans(result.trace, method, namespace: namespace)) {
        spans.record(span);
      }
    } on Object {
      // Drop the spans. A span must not change the response.
    }
    try {
      StandardMetrics.ofRequest(result.trace, method, namespace: namespace).forEach(record);
      for (final settled in result.effects) {
        final outcome = settled.status == .discarded ? 'dropped' : 'recorded';
        record(StandardMetrics.effect(type: typeOf(settled), mode: modeOf(settled), outcome: outcome));
      }
    } on Object {
      // Drop the measurements. A metric must not change the response.
    }
    final after = result.afterResponse;
    if (after == null || result.effects.isEmpty) return result;
    return Handled(
      result.response,
      result.trace,
      effects: result.effects,
      streamed: result.streamed,
      afterResponse: () async {
        await after();
        for (final settled in result.effects) {
          switch (settled.status) {
            case .delivered || .failed:
              record(
                StandardMetrics.effect(type: typeOf(settled), mode: modeOf(settled), outcome: settled.status.name),
              );
            case .discarded || .stored || .pending:
              break;
          }
        }
      },
    );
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
  void _noteDeprecations(Endpoint<Object?> endpoint, RequestParts parts, ApiVersion version, TraceRecorder trace) {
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
  List<DeprecatedUse> _deprecatedUses(DecisionTrace trace) {
    final uses = <DeprecatedUse>[];
    for (final step in trace.steps) {
      switch (step) {
        case NodeVisited(node: Node.resolveVersion, :final issues?):
          for (final issue in issues) {
            if (issue.kind case VersionRetired(:final version) when versions.infoOf(version) != null) {
              final info = versions.infoOf(version)!;
              uses.add(
                DeprecatedUse(
                  version: version,
                  since: info.deprecated ?? info.sunset,
                  sunset: info.sunset,
                  link: info.migrationGuide,
                ),
              );
            }
          }
        case NoteRecorded(key: 'version', value: {'version': final String text}):
          for (final info in versions.versions) {
            if ('${info.version}' == text && info.deprecated != null) {
              uses.add(
                DeprecatedUse(
                  version: info.version,
                  since: info.deprecated,
                  sunset: info.sunset,
                  link: info.migrationGuide,
                ),
              );
            }
          }
        case NoteRecorded(
          key: 'deprecated_used',
          value: {'field': final String field} && final data,
        ):
          uses.add(
            DeprecatedUse(field: field, since: parseIsoDate(data['since']), sunset: parseIsoDate(data['sunset'])),
          );
        // The loop reads only some notes of the trace. Each other step has no effect.
        // ignore: avoid-wildcard-cases-with-sealed-classes
        default:
          break;
      }
    }
    return uses;
  }

  /// The post steps for each response: the header `X-Request-Id`, the security headers, `no-store` for an
  /// authenticated caller, the version headers, and no body for `HEAD`.
  Handled _post(RawRequest request, Handled handled) {
    final response = handled.response;
    final body = response.body;
    final strip = request.method == HttpMethod.head && (body.stream != null || (body.bytes?.isNotEmpty ?? false));
    final secure = security.headers;
    var headers = response.headers.set('x-request-id', request.meta.requestId).resetAll(SecureHeaders.removed);
    // An HTML page gets the HTML policy. The route can add sources to it, but it cannot remove a source.
    final html = body.contentType?.toLowerCase().startsWith('text/html') ?? false;
    final routePolicy = response.headers.first('content-security-policy');
    headers = headers.setAll(SecureHeaders.values);
    if (html) headers = headers.set('Content-Security-Policy', SecureHeaders.htmlPolicyWith(routePolicy));
    if (secure.hstsFor(request.uri)) headers = headers.set('Strict-Transport-Security', secure.hstsValue);
    headers = _cacheControl(headers, response.status, handled.trace);
    headers = _versionHeaders(headers, handled.trace);
    if (!_isPreflight(request)) {
      headers = _corsHeaders(request, headers);
    } else if (headers.first('access-control-allow-origin') == null) {
      // A route with its own `OPTIONS` endpoint answered the preflight. Add the preflight headers to its answer.
      headers = _routePreflightHeaders(request, headers);
    }
    headers = deprecationHeaders(headers, _deprecatedUses(handled.trace), now: clock.now());
    if (languages.isNotEmpty) headers = _addVary(headers, const ['Accept-Language']);
    return Handled(
      RawResponse(
        status: response.status,
        headers: headers,
        // A `HEAD` response has no bytes, but it keeps the length of the `GET` body (RFC 9110, section 9.3.2).
        // The adapter writes that length to `Content-Length`. A stream of unknown length gives no length.
        body: strip
            ? EncodedBody.stream(
                const Stream.empty(),
                length: body.length,
                contentType: body.contentType,
                contentEncoding: body.contentEncoding,
              )
            : body,
      ),
      handled.trace,
      afterResponse: handled.afterResponse,
      effects: handled.effects,
    );
  }

  /// Compares the issues of a problem response with the issues that its endpoint documents.
  ///
  /// For each code that the endpoint does not document, the trace gets the note `issues.undeclared`, and the
  /// metric `cadence.issues.undeclared` counts it. The app writes one `warn` log for each endpoint and code. The
  /// response does not change. The internal issues, the `429` issues of the limits of the app, and the responses
  /// `500` and `503` and of an interceptor are not compared.
  Handled _undeclared(RawRequest request, Handled handled) {
    final trace = handled.trace;
    final name = trace.endpoint;
    final status = trace.status;
    if (name == null || status < 400 || status == 500 || status == 503) return handled;
    if (trace.terminalNode == .intercepted) return handled;
    final documented = _documentedCodes[name];
    if (documented == null) return handled;
    final limits = {RateLimited.info.code, QuotaExceeded.info.code};
    final codes = {
      for (final issue in trace.terminalIssues)
        if (issue.kind.visibility != .internal && !documented.contains(issue.code) && !limits.contains(issue.code))
          issue.code,
    };
    if (codes.isEmpty) return handled;
    for (final code in codes) {
      if (!_undeclaredWarned.add('$name $code')) continue;
      _logger.warn(
        'An endpoint gave an issue that it does not declare. Add the kind to its issues.',
        fields: {'requestId': request.meta.requestId, 'endpoint': name, 'code': code},
      );
    }
    return Handled(
      handled.response,
      DecisionTrace(
        requestId: trace.requestId,
        traceId: trace.traceId,
        parentSpanId: trace.parentSpanId,
        span: trace.span,
        startedAt: trace.startedAt,
        duration: trace.duration,
        status: status,
        terminalNode: trace.terminalNode,
        endpoint: name,
        routeTemplate: trace.routeTemplate,
        workId: trace.workId,
        droppedSteps: trace.droppedSteps,
        steps: [
          ...trace.steps,
          for (final code in codes) NoteRecorded(trace.duration, StandardMetrics.undeclaredNote, code),
        ],
      ),
      afterResponse: handled.afterResponse,
      effects: handled.effects,
      streamed: handled.streamed,
    );
  }

  /// Gives the `500` response for an exception, records it in the [trace], and writes it to the log.
  Handled _safetyNet(RawRequest request, TraceRecorder trace, Object error, StackTrace stackTrace) {
    _logThrown(request, error, stackTrace);
    final issues = Issues.single(Unexpected(error, stackTrace));
    trace
      ..safetyNet(error, stackTrace)
      ..visit(.safetyNet, .fail, issues: issues);
    return _reject(request, trace, .safetyNet, issues, accept: .any);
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
    final accept = AcceptHeader.parse(request.header('accept'));
    Handled halt(Node node, Answer answer, Issues issues, {int? status}) {
      trace.visit(node, answer, issues: issues);
      return _reject(request, trace, node, issues, accept: accept, status: status);
    }

    if (system.isServiceAvailable?.call() case Fail(:final issues)) {
      return halt(.isServiceAvailable, .no, issues, status: 503);
    }
    trace.visit(.isServiceAvailable, .yes);

    final uri = request.uri;
    final uriLength = uri.path.length + (uri.hasQuery ? uri.query.length + 1 : 0);
    final limits = security.limits;
    if (uriLength > limits.uriLength) {
      final bound = Bound(measure: .length, limit: limits.uriLength);
      return halt(.isUriTooLong, .yes, Issues.single(TooLarge(bound), source: .path), status: 414);
    }
    trace.visit(.isUriTooLong, .no);

    if (request.headers.byteLength > limits.headerBytes) {
      final bound = Bound(measure: .bytes, limit: limits.headerBytes);
      final issues = Issues.single(TooLarge(bound), source: .header);
      return halt(.areHeadersTooLarge, .yes, issues, status: 431);
    }
    trace.visit(.areHeadersTooLarge, .no);

    // The check of the dot segments runs after the router, so that it can read the flag of the route.
    final dotted = !limits.allowDotSegments && hasDotSegment(uri.path);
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

    // A browser sends a preflight with no version header, and with `Accept: */*`. Thus answer it before the version
    // resolution, with the methods of the path in each version. A path with a dot segment does not get this answer.
    if (!dotted && _isPreflight(request)) {
      final methods = _table.allowedMethods(versions.unversionedPath(request.routePath));
      if (methods.isNotEmpty && !methods.contains(HttpMethod.options)) {
        trace
          ..visit(.routeMatched, .yes)
          ..visit(.isMethodOptions, .yes);
        return _preflight(request, trace, [
          for (final allowed in {...methods, HttpMethod.options}) allowed.value,
        ]);
      }
    }

    final ResolvedVersion resolved;
    switch (resolveVersionWith(versions, accept, request, now: clock.now())) {
      case Fail(:final issues):
        return halt(.resolveVersion, .fail, issues, status: issues.status);
      case Pass(:final value):
        resolved = value;
    }
    if (!versions.isSingle) {
      trace
        ..visit(.resolveVersion, .pass)
        ..note('version', {
          'version': '${resolved.version}',
          'source': ?resolved.source?.label,
          if (resolved.requested case final requested? when requested != resolved.version) 'requested': '$requested',
        });
    }
    final matches = _table.matches(resolved.path);

    final method = request.method;
    if (!system.knownMethods.contains(method)) {
      return halt(.isMethodImplemented, .no, Issues.single(NotImplemented(method.value)), status: 501);
    }
    trace.visit(.isMethodImplemented, .yes);

    final version = resolved.version;
    final methods = matches.allowedMethods(version: version);
    if (methods.isEmpty) {
      if (dotted) {
        trace.visit(.routeMatched, .no);
        return refuseDotSegments();
      }
      final available = matches.availableIn(versions.known);
      final hint = available.isEmpty ? null : AvailableIn(available);
      return halt(.routeMatched, .no, Issues.single(const NotFound('route'), hint: hint));
    }
    trace.visit(.routeMatched, .yes);
    final allow = [
      for (final allowed in {...methods, HttpMethod.options}) allowed.value,
    ];

    Handled notAllowed(Node node, Answer answer) {
      if (dotted) return refuseDotSegments();
      final handled = halt(node, answer, Issues.single(MethodNotAllowed(method.value, allow)), status: 405);
      return handled.withHeader('allow', allow.join(', '));
    }

    if (method == HttpMethod.options && !methods.contains(HttpMethod.options)) {
      if (dotted) return refuseDotSegments();
      trace.visit(.isMethodOptions, .yes);
      return _preflight(request, trace, allow);
    }
    trace.visit(.isMethodOptions, .no);

    if (method == HttpMethod.trace && !system.allowTrace) return notAllowed(.isMethodTrace, .yes);
    trace.visit(.isMethodTrace, .no);

    switch (matches.find(method, version: version)) {
      case RouteMatched(:final route, :final parameters):
        trace
          ..endpoint = route.endpoint.name
          ..routeTemplate = route.endpoint.path
          ..visit(.isMethodAllowed, .yes);
        if (dotted) {
          if (!route.allowDotSegments) return refuseDotSegments();
          trace.visit(.hasDotSegments, .skipped);
        }
        if (_shed(route, trace) case final issues?) {
          final wait = security.limits.inFlightRetryAfter;
          return halt(
            .isOverloaded,
            .yes,
            issues,
            status: 503,
          ).withHeader('retry-after', '${wholeSeconds(wait)}', replace: true);
        }
        final rates = _rates[trace] = _RateHeaders();
        final earlyLimits = rateLimits.of(route.endpoint).where(checksEarly).toList();
        final early = rateLimitChecks(earlyLimits, app: rateLimits, endpoint: route.endpoint, request: request);
        final earlySlots = concurrentBuckets(earlyLimits, app: rateLimits, endpoint: route.endpoint, request: request);
        if (await _rateLimit(early, request, trace, declared: earlyLimits.isNotEmpty, slots: earlySlots)
            case (final issues, final answer)?) {
          return rates.apply(halt(.isRateLimited, answer, issues));
        }
        Handled? processed;
        Future<RawResponse> engine(Exchange<R> exchange) async {
          final handled = await _process(exchange, route, accept);
          processed = handled;
          return handled.response;
        }
        final exchange = Exchange<R>(
          request: request,
          endpoint: route.endpoint,
          pathParameters: parameters,
          root: root,
          trace: trace,
          version: version,
        );
        final response = await _intercept(exchange, 0, engine);
        switch (processed) {
          case null:
            trace.visit(.intercepted, .yes);
            return rates.apply(
              Handled(response, trace.finish(status: response.status, terminalNode: .intercepted)),
            );
          case final handled when identical(handled.response, response):
            return rates.apply(handled);
          case final handled:
            // An interceptor replaced the response. The work settled, so its after-response work stays.
            return rates.apply(
              Handled(
                response,
                trace.finish(status: response.status, terminalNode: handled.trace.terminalNode),
                afterResponse: handled.afterResponse,
                effects: handled.effects,
              ),
            );
        }
      case RouteMethodNotAllowed() || RouteNotFound() || RouteNotInVersion():
        return notAllowed(.isMethodAllowed, .no);
    }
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
    Route<Object?, D> route,
    D deps,
    TraceRecorder trace,
  ) async {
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

  void _logSent(Issues logged, RawRequest request, Endpoint<Object?> endpoint, TraceRecorder trace) {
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
    Identity? identity,
    Endpoint<Object?> endpoint,
    RawRequest request,
    TraceRecorder trace,
  ) async {
    final context = FlagContext(
      subject: identity?.subject,
      tenant: identity?.tenant,
      endpoint: endpoint.name,
      requestId: request.meta.requestId,
    );
    final source = flags;
    if (source == null) return RequestFlags(.empty, context, note: trace.note);
    Checked<FlagSnapshot> read;
    try {
      read = await source.read();
    } on Object catch (error, stackTrace) {
      read = Fail(Issues.single(Unexpected(error, stackTrace)));
    }
    final snapshot = switch (read) {
      Pass(:final value) => value,
      Fail(:final issues) => () {
        _logger.warn('flags.read_failed', fields: {'requestId': request.meta.requestId, 'issues': issues.toString()});
        return FlagSnapshot.empty;
      }(),
    };
    return RequestFlags(snapshot, context, note: trace.note);
  }
}
