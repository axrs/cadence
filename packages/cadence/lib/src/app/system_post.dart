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

/// The steps of the SYSTEM phase that add the last headers, catch an error and write the logs.
extension _PostSteps<R, D> on App<R, D> {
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
      socket: handled.socket,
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
      socket: handled.socket,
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
}
