part of 'app.dart';

/// The steps of [App] that open, guard, answer and log each request.
extension _HandleSteps<R, D> on App<R, D> {
  /// The language tag and the messages that the `Accept-Language` of [request] chooses.
  ///
  /// If the app has no [languages], or the header agrees with no language, the result is the [defaultLanguage].
  ///
  /// The app chooses the language one time for each request, and keeps the result.
  (String, IssueMessages) _languageOf(RawRequest request) {
    if (languages.isEmpty) return (defaultLanguage, messages);
    if (_chosenLanguages[request] case final (String, IssueMessages) chosen) return chosen;
    final tag = chooseLanguage([defaultLanguage, ...languages.keys], request.header('accept-language'));
    final chosen = switch (languages[tag]) {
      final found? => (tag!, found),
      null => (defaultLanguage, messages),
    };
    _chosenLanguages[request] = chosen;
    return chosen;
  }

  /// Whether [route] runs with no work, although the app has a unit of work.
  bool _noWork(Route<Object?, D> route) =>
      work != null && work is! NoUnitOfWork && _scopeOf(route, workDefaults) == .none;

  Future<Handled> _handle(RawRequest received, {required bool explain}) async {
    final (request, trace) = _opened(received, explain: explain);
    final handled = await _guarded(request, trace);
    return _afterAnswer(request, trace, handled);
  }

  /// Gives the request with its id and trace id, and the recorder of its trace.
  (RawRequest, TraceRecorder) _opened(RawRequest received, {required bool explain}) {
    final parent = _parentSpan(received);
    final identified = _withRequestId(received);
    final request = parent == null
        ? identified
        : identified.copyWith(meta: identified.meta.withTraceId(parent.traceId));
    final trace = TraceRecorder(
      requestId: request.meta.requestId,
      traceId: request.meta.traceId,
      parentSpanId: parent?.spanId,
      tracestate: parent?.tracestate,
    );
    if (!identical(request, received)) trace.note('request_id.adapter', received.meta.requestId);
    if (explain) {
      _explaining[trace] = true;
      trace.note('explain', true);
    }
    return (request, trace);
  }

  /// Answers the request in a guarded zone. An error gives the response of the safety net.
  ///
  /// An error after the response goes only to the log.
  Future<Handled> _guarded(RawRequest request, TraceRecorder trace) {
    final done = Completer<Handled>();
    runZonedGuarded(
      () async {
        final Handled handled;
        try {
          handled = await _answer(request, trace);
        } on Object catch (error, stackTrace) {
          return _complete(done, () => _safetyNet(request, trace, error, stackTrace: stackTrace));
        }
        _complete(done, () => _withSafeHeaders(request, trace, handled));
      },
      (error, stackTrace) {
        if (done.isCompleted) return _logThrown(request, error, stackTrace, afterResponse: true);
        done.complete(_safetyNet(request, trace, error, stackTrace: stackTrace));
      },
    );
    return done.future;
  }

  /// Gives the [handled] response, or a `500` from the safety net if a header of the response is not safe.
  ///
  /// A header with CR, LF or NUL can split the response. A server also refuses a name that is not a token, and a
  /// value with a character that is not visible ASCII.
  Handled _withSafeHeaders(RawRequest request, TraceRecorder trace, Handled handled) {
    final name = _unsafeHeader(handled.response.headers);
    if (name == null) return handled;
    final error = StateError('the response header $name is not a token, or its value is not visible ASCII');
    return _safetyNet(request, trace, error, stackTrace: .current);
  }

  /// Runs the steps after the answer. These steps are:
  ///
  /// - the post steps.
  /// - the release of the held work and the slots.
  /// - the log, the metrics and the trace.
  /// - the write timeout.
  Future<Handled> _afterAnswer(RawRequest request, TraceRecorder trace, Handled handled) async {
    final posted = _posted(request, handled);
    await _dropHeld(trace, posted.response);
    final result = _freeSlots(request, trace, posted);
    _logSummary(request, result);
    final kept = _keepTrace(request, _measure(request, result));
    final stored = await _storedSocket(request, trace, kept);
    return stored.withWriteTimeout(_writeTimeouts[stored.trace.endpoint] ?? _writeTimeout);
  }

  /// Stores the connection of an accepted open of a socket, and gives [handled].
  ///
  /// If the final response is not `101`, gives [handled] with no connection. If the store fails, gives the
  /// response of the safety net, so the adapter does not upgrade the socket.
  Future<Handled> _storedSocket(RawRequest request, TraceRecorder trace, Handled handled) async {
    final (socket, store) = (handled.socket, connections);
    if (socket == null || store == null) return handled;
    if (handled.response.status != 101) return handled.withSocket(null);
    if ((await store.put(socket)).issuesOrNull case final issues?) {
      final error = StateError('the store of the connections failed: ${_logger.redaction.codes(issues)}');
      return _safetyNet(request, trace, error, stackTrace: .current);
    }
    return handled;
  }

  /// Gives the [handled] response after the post steps. If a post step throws, gives the response without the post
  /// steps, because `handle` does not throw.
  Handled _posted(RawRequest request, Handled handled) {
    try {
      return _undeclared(request, _post(request, handled));
    } on Object {
      return handled;
    }
  }

  /// Writes the summary of the request to the log, if the policy of the logs asks for it.
  void _logSummary(RawRequest request, Handled result) {
    final logs = observability.logs;
    if (!logs.summary) return;
    RequestSummary.of(result.trace).writeTo(_requestLogger(request), logBadRequests: logs.logBadRequests);
  }
}
