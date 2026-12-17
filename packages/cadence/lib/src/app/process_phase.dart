part of 'app.dart';

/// The steps of the ACCEPT and PROCESS phases of [App].
extension _ProcessPhase<R, D> on App<R, D> {
  /// Runs the request on its [route], after the interceptors, in the unit of work of the request.
  ///
  /// If the app has a [work], the dependencies of the request are bound to a new work. If the work does not begin,
  /// the response is `503`. When the response is made, the settle step commits the work or rolls it back. If the
  /// app has no [work], the dependencies come from the `unbound` function. A route with the scope `WorkScope.none`
  /// gets no work, and its dependencies come from the `unbound` function of [work].
  ///
  /// The request must complete before its deadline. The deadline is the deadline of the runtime, or the time now
  /// plus the timeout of the endpoint, whichever comes first. If the deadline passes, the response is `504`, and
  /// the work rolls back.
  Future<Handled> _process(Exchange<R> received, Route<Object?, D> route, AcceptHeader accept) async {
    final unit = work;
    if (unit is NoUnitOfWork<R, D>) received.trace.note('work.none', unit.reason);
    final deadline = _deadline(route.endpoint, received.request.meta.deadline);
    final exchange = _withDeadline(received, deadline);
    final noWork = _noWork(route);
    if (noWork) exchange.trace.note('work.scope', WorkScope.none.name);
    if (unit == null || unit is NoUnitOfWork || noWork) {
      // `App.build` makes sure that the function exists for each request that comes here.
      final unbound = noWork ? (unit!.unbound ?? _unbound)! : _unbound!;
      return _processUnbound(exchange, route, (accept: accept, unbound: unbound, deadline: deadline));
    }
    return _processInWork(exchange, route, (accept: accept, unit: unit, deadline: deadline));
  }

  /// Runs the request with the dependencies of [at] and no unit of work, before the deadline.
  ///
  /// After the deadline, the handler can still run. Its effects do not go out.
  Future<Handled> _processUnbound(
    Exchange<R> exchange,
    Route<Object?, D> route,
    ({AcceptHeader accept, D Function(R root) unbound, DateTime deadline}) at,
  ) async {
    final (request, trace) = (exchange.request, exchange.trace);
    RequestContext? ctx;
    final processed = await _beforeDeadline(
      at.deadline,
      request,
      trace: trace,
      () => _processWith(exchange, route, at.accept, deps: at.unbound(exchange.root), opened: (opened) => ctx = opened),
    );
    final records = ctx?.effects.records ?? const <RecordedEffect>[];
    if (processed == null) {
      if (records.isNotEmpty) trace.note('effects.discarded', records.length);
      return _timedOut(request, trace, accept: at.accept, deadline: at.deadline);
    }
    if (records.isEmpty) return processed;
    return _settleUnbound(exchange, route, (handled: processed, ctx: ctx, accept: at.accept));
  }

  /// Delivers or discards the effects of a request with no unit of work. The policy still decides if the effects go
  /// out.
  Handled _settleUnbound(
    Exchange<R> exchange,
    Route<Object?, D> route,
    ({Handled handled, RequestContext? ctx, AcceptHeader accept}) done,
  ) {
    final (request, trace, ctx) = (exchange.request, exchange.trace, done.ctx);
    final records = ctx?.effects.records ?? const <RecordedEffect>[];
    final discarded = _settled(records, committed: false);
    if ((_explaining[trace] ?? false) || !_commits(route, done.handled, ctx: ctx, trace: trace)) {
      trace.note('effects.discarded', records.length);
      return _finished(trace, done.handled, effects: discarded);
    }
    if (_settler.check(.request, records) ?? _outboxWithNoWork(records) case final issues?) {
      trace.visit(.settle, .fail, issues: issues);
      final rejected = _reject(request, trace, _settleFailed, at: .settle, accept: done.accept, status: 500);
      return rejected.withEffects(discarded);
    }
    trace.note('effects.delivered', records.length);
    final settled = _settled(records, committed: true);
    final origin = _originOf(request, route, ctx: ctx, trace: trace);
    Future<void> deliver() => _deliver(exchange.root, request, settled, origin: origin);
    return _finished(trace, done.handled, effects: settled, afterResponse: deliver);
  }

  /// Gives the options of the work of the [request]: the options of the [route] over the defaults of the app.
  WorkOptions _workOptions(RawRequest request, Route<Object?, D> route) => WorkOptions.resolve(
    route: route.work,
    app: workDefaults,
    method: request.method,
    deadline: request.meta.deadline,
    now: DateTime.now().toUtc(),
  );

  /// Runs the request in a new work of the unit of [at]. If the work fails as a concurrent update, runs the
  /// request again, while the retry policy of the unit allows it.
  Future<Handled> _processInWork(
    Exchange<R> exchange,
    Route<Object?, D> route,
    ({AcceptHeader accept, UnitOfWork<R, D> unit, DateTime deadline}) at,
  ) async {
    final options = _workOptions(exchange.request, route);
    exchange.trace.note('work.options', options.toData());
    final retry = at.unit.retry;
    for (var attempt = 1; ; attempt++) {
      final (handled, again) = await _attempt(
        exchange,
        route,
        at.accept,
        unit: at.unit,
        options: options,
        deadline: at.deadline,
      );
      if (!again) return handled;
      if (attempt >= retry.attempts) return _attemptsRanOut(exchange, at.accept, retry);
      exchange.trace.note('work.retry', attempt);
      await Future<void>.delayed(retry.backoff.delay(attempt));
    }
  }

  /// Gives the `409` after the last attempt. The caller can try again later, after `Retry-After`.
  Handled _attemptsRanOut(Exchange<R> exchange, AcceptHeader accept, RetryPolicy retry) {
    final (request, trace) = (exchange.request, exchange.trace);
    final issues = Issues.single(UnitOfWork.concurrentUpdate);
    trace.visit(.settle, .fail, issues: issues);
    final rejected = _reject(request, trace, issues, at: .settle, accept: accept, status: 409);
    final seconds = (retry.backoff.max.inMilliseconds / 1000).ceil();
    final response = rejected.response;
    return Handled(
      RawResponse(
        status: response.status,
        headers: response.headers.set('Retry-After', seconds < 1 ? 1 : seconds),
        body: response.body,
      ),
      rejected.trace,
    );
  }

  /// The deadline of a request to [endpoint]: the time now plus the timeout, or the deadline of the [runtime] if
  /// it comes first.
  DateTime _deadline(Endpoint<Object?> endpoint, DateTime? runtime) {
    final own = DateTime.now().toUtc().add(security.limits.timeoutsOf(endpoint).request!);
    return runtime != null && runtime.isBefore(own) ? runtime : own;
  }

  /// Gives the result of [run], or `null` if [deadline] passes first.
  ///
  /// The engine cannot stop [run]. If [run] throws after the deadline, the app writes the exception to the log
  /// as an error after the response.
  ///
  /// If the deadline passes first, the handler still runs. The request keeps its slots of the `concurrent` rate limits
  /// and of `inFlight` until the handler ends, because the handler still uses the resources. See [_freeSlots].
  Future<Handled?> _beforeDeadline(
    DateTime deadline,
    RawRequest request,
    Future<Handled> Function() run, {
    required TraceRecorder trace,
  }) {
    final done = Completer<Handled?>();
    final running = Completer<void>();
    final left = deadline.difference(DateTime.now().toUtc());
    final timer = Timer(left.isNegative ? .zero : left, () {
      if (done.isCompleted) return;
      _lateRuns[trace] = running.future;
      done.complete(null);
    });
    unawaited(
      run().whenComplete(running.complete).then((handled) {
        timer.cancel();
        if (!done.isCompleted) done.complete(handled);
      }, onError: (Object error, StackTrace stackTrace) => _lateError(request, (done, timer), (error, stackTrace))),
    );
    return done.future;
  }

  /// Gives the [thrown] error to the completer of the [run], and stops its timer. If the deadline passed already,
  /// writes the error to the log.
  void _lateError(RawRequest request, (Completer<Handled?>, Timer) run, (Object, StackTrace) thrown) {
    final ((done, timer), (error, stackTrace)) = (run, thrown);
    timer.cancel();
    if (done.isCompleted) return _logThrown(request, error, stackTrace, afterResponse: true);
    done.completeError(error, stackTrace);
  }

  /// Gives the `504` response for a request that did not complete before its [deadline].
  Handled _timedOut(
    RawRequest request,
    TraceRecorder trace, {
    required AcceptHeader accept,
    required DateTime deadline,
  }) {
    final issues = Issues.single(const DeadlineExceeded(), source: .internal);
    trace
      ..note('deadline.passed', deadline.toIso8601String())
      ..visit(.handle, .fail, issues: issues);
    return _reject(request, trace, issues, at: .handle, accept: accept, status: 504);
  }

  /// Runs the REQUEST, ACCEPT and PROCESS phases of the request, with the [deps] of the request.
  Future<Handled> _processWith(
    Exchange<R> exchange,
    Route<Object?, D> route,
    AcceptHeader accept, {
    required D deps,
    void Function(RequestContext ctx)? opened,
    void Function(_KeyClaim claim)? claimed,
  }) => _Process<R, D>(this, exchange, route, accept: accept, deps: deps, opened: opened, claimed: claimed).run();
}
