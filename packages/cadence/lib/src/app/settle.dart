part of 'app.dart';

/// The issues of the response if the effects of a request fail the check of the settler.
///
/// The trace keeps the real issues. Too many effects is an error of the app, so the client does not see the limit.
final _settleFailed = Issues.single(const Internal());

/// Whether [issues] has a `Conflict` that a concurrent update caused.
bool _isConcurrentUpdate(Issues? issues) =>
    issues?.any(
      (issue) => switch (issue.kind) {
        Conflict(:final reason) => reason == UnitOfWork.concurrentUpdate.reason,
        // An issue has many kinds, and an app adds its own. The other kinds share one answer.
        // ignore: avoid-wildcard-cases-with-sealed-classes
        _ => false,
      },
    ) ??
    false;

/// Releases the key of [claim] after a rollback or a failed commit. Then the client can send the same key again.
///
/// If the release fails, the lease of the claim ends later. The [trace] tells the result.
Future<void> _release(_KeyClaim claim, TraceRecorder trace) async {
  final released = await claim.store.release(claim.key);
  trace.note('idempotency.release', released is Pass ? 'released' : 'failed');
}

/// The issues of the node that decided the status of [trace], or `null` if that node has no issues.
Issues? _issuesOf(DecisionTrace trace) {
  for (final step in trace.steps.reversed) {
    if (step case NodeVisited(:final node, :final issues) when node == trace.terminalNode) return issues;
  }
  return null;
}

/// Gives the pending operations of the `EnqueueJob` effects in [records] that start an operation, with the caller
/// of [ctx].
List<StoredOperation> _pendingOperations(List<RecordedEffect> records, RequestContext? ctx) => [
  for (final record in records)
    if (record.effect case EnqueueJob(:final job, operation: true))
      StoredOperation(
        OperationStatus.pending(record.effectId, job, record.recordedAt),
        subject: ctx?.identity?.subject,
        tenant: ctx?.identity?.tenant,
        issuer: ctx?.identity?.issuer,
      ),
];

/// The work of a streamed body. The work stays open until the client reads the stream to its end.
final class _Held<D> {
  _Held(this.work, this.request);

  final Work<D> work;
  final RawRequest request;

  /// The stream that settles the work when it ends.
  Stream<List<int>>? stream;

  /// `true` after a listener starts to read the [stream].
  bool started = false;

  /// `true` after the work commits or rolls back.
  bool settled = false;
}

/// The steps of [App] that run an attempt, settle the unit of work and dispatch the effects.
extension _Settle<R, D> on App<R, D> {
  /// Runs one attempt of the request on its [route], in a new work of [unit].
  ///
  /// Gives the result, and `true` if the work failed as a concurrent update and did not commit. Then the engine can
  /// run the request again.
  Future<(Handled, bool)> _attempt(
    Exchange<R> exchange,
    Route<Object?, D> route,
    AcceptHeader accept,
    UnitOfWork<R, D> unit,
    WorkOptions options,
    DateTime deadline,
  ) async {
    final request = exchange.request;
    final trace = exchange.trace;
    final Work<D> begun;
    switch (await unit.begin(exchange.root, requestId: request.meta.requestId, options: options)) {
      case Fail(:final issues):
        trace
          ..work(.begin, issues: issues)
          ..visit(.isServiceAvailable, .no, issues: issues);
        return (_reject(request, trace, .isServiceAvailable, issues, accept: accept, status: 503), false);
      case Pass(:final value):
        begun = value;
    }
    trace
      ..workId = begun.id
      ..work(.begin, workId: begun.id);
    RequestContext? ctx;
    _KeyClaim? claim;
    var committed = false;
    var eager = const <SettledEffect>[];
    var delivered = const <SettledEffect>[];
    var settled = const <SettledEffect>[];
    var discarded = const <SettledEffect>[];
    Handled handled;
    try {
      final processed = await Work.runIn(
        begun,
        () => _beforeDeadline(
          deadline,
          request,
          () => _processWith(
            exchange,
            route,
            accept,
            begun.deps,
            opened: (opened) => ctx = opened,
            claimed: (value) => claim = value,
          ),
        ),
        onRefused: (work, refusal) => _logRefused(request, work, refusal),
      );
      final records = ctx?.effects.records ?? const <RecordedEffect>[];
      discarded = _settled(records, committed: false);
      // After the deadline, the handler can still run. The work rolls back, so a later store call is refused.
      handled = processed ?? _timedOut(request, trace, accept, deadline);
      // A `HEAD` response has no body, so the client does not read the stream. Then the work settles now.
      final streams = processed != null && processed.streamed && request.method != HttpMethod.head && records.isEmpty;
      if (processed != null && processed.streamed && records.isNotEmpty) {
        final issues = Issues.single(Unexpected(StateError('A stream cannot record effects.')));
        trace.visit(.settle, .fail, issues: issues);
        return (
          _reject(request, trace, .settle, issues, accept: accept, status: 500).withEffects(discarded),
          false,
        );
      }
      if (streams) {
        // The items read the stores while the client reads the body. Thus the work stays open until the stream
        // ends, and then it settles.
        committed = true;
        trace
          ..note('work.held', 'stream')
          ..visit(.settle, .yes);
        final response = handled.response;
        final held = _held[trace] = _Held(begun, request);
        handled = Handled(
          RawResponse(
            status: response.status,
            headers: response.headers,
            body: EncodedBody.stream(
              held.stream = _heldFor(response.body.stream!, held),
              contentType: response.body.contentType,
              fixesMediaType: response.body.fixesMediaType,
            ),
          ),
          handled.trace,
        );
      } else if (processed != null && !(_explaining[trace] ?? false) && _commits(route, handled, ctx, trace)) {
        if (_settler.check(.request, records) case final issues?) {
          // A failure in the settle step keeps nothing. The response becomes a 500.
          trace.visit(.settle, .fail, issues: issues);
          return (
            _reject(request, trace, .settle, _settleFailed, accept: accept, status: 500).withEffects(discarded),
            false,
          );
        }
        // Add the outbox effects in the work, so that they commit with the data.
        final appended = switch (_settler.envelopes(_originOf(request, route, ctx, trace), records)) {
          Pass(value: final envelopes) when envelopes.isEmpty => Checked.ok,
          Pass(value: final envelopes) => await Work.runIn(begun, () async {
            trace.note('effects.appended', envelopes.length);
            return _outbox!(begun.deps).append(envelopes);
          }),
          Fail(:final issues) => Fail<void>(issues),
        };
        if (appended case Fail(:final issues)) {
          trace.visit(.settle, .fail, issues: issues);
          return (
            _reject(request, trace, .settle, issues, accept: accept, status: 500).withEffects(discarded),
            false,
          );
        }
        final pending = _pendingOperations(records, ctx);
        if (pending.isNotEmpty) {
          // Add the operations in the work, so that a client can read them as soon as it gets the response.
          final added = await Work.runIn(begun, () => _addOperations(begun.deps, pending));
          if (added case Fail(:final issues)) {
            trace.visit(.settle, .fail, issues: issues);
            return (
              _reject(request, trace, .settle, issues, accept: accept, status: 500).withEffects(discarded),
              false,
            );
          }
          trace.note('operations.added', pending.length);
        }
        if (claim case final claim?) {
          // Complete or release the key in the work, so that it commits with the data.
          final settled = await Work.runIn(begun, claim.settle);
          trace.note('idempotency.settle', claim.response == null ? 'released' : 'completed');
          if (settled case Fail(:final issues)) {
            trace.visit(.settle, .fail, issues: issues);
            return (
              _reject(request, trace, .settle, issues, accept: accept, status: 500).withEffects(discarded),
              false,
            );
          }
        }
        committed = true;
        final commit = await begun.commit();
        trace.work(.commit, workId: begun.id, issues: commit.issuesOrNull);
        if (commit case Fail(:final issues)) {
          // A failure in the settle step keeps nothing. The response becomes a 500, or the request runs again.
          if (claim case final claim?) await _release(claim, trace);
          trace.visit(.settle, .fail, issues: issues);
          return (
            _reject(request, trace, .settle, issues, accept: accept, status: 500).withEffects(discarded),
            _isConcurrentUpdate(issues),
          );
        }
        trace.visit(.settle, .yes);
        // After the response, the engine delivers the eager outbox effects and the `afterCommit` effects. The relay
        // delivers the other outbox effects, and each eager effect that the engine did not deliver.
        settled = _settled(records, committed: true);
        eager = [
          for (final effect in settled)
            if (effect.delivery == .outbox && effect.eager) effect,
        ];
        delivered = [
          for (final effect in settled)
            if (effect.delivery == .afterCommit) effect,
        ];
        if (eager.isNotEmpty) trace.note('effects.eager', eager.length);
        if (delivered.isNotEmpty) trace.note('effects.delivered', delivered.length);
      } else {
        if (records.isNotEmpty) trace.note('effects.discarded', records.length);
        trace.visit(.settle, .no);
      }
    } finally {
      // Roll back if the work did not commit, also if the request or the policy throws.
      if (!committed) {
        await _rollback(begun, request, trace);
        // Release the key after the rollback, so that the client can send the same key again. A store that
        // claimed the key in the transaction does nothing here.
        if (claim case final claim?) await _release(claim, trace);
      }
    }
    // Make the trace again, so that it has the steps of the settle step.
    final result = handled.trace;
    return (
      Handled(
        handled.response,
        trace.finish(status: result.status, terminalNode: result.terminalNode),
        afterResponse: eager.isEmpty && delivered.isEmpty
            ? null
            : () async {
                await _dispatch(eager, unit, exchange.root, request, trace.span);
                if (delivered.isNotEmpty) {
                  await _deliver(delivered, exchange.root, request, _originOf(request, route, ctx, trace));
                }
              },
        effects: committed ? settled : discarded,
      ),
      !committed && _isConcurrentUpdate(_issuesOf(result)),
    );
  }

  /// Gives the bytes of [body], and settles the work of [held] when the stream ends.
  ///
  /// If the stream ends normally, the work commits. If the client stops the stream, or the stream gives an error,
  /// the work rolls back. A failure of the settle step goes to the log, because the response is sent already.
  Stream<List<int>> _heldFor(Stream<List<int>> body, _Held<D> held) async* {
    held.started = true;
    var complete = false;
    try {
      yield* body;
      complete = true;
    } finally {
      await _settleHeld(held, commit: complete);
    }
  }

  /// Commits or rolls back the work of [held] one time. A failure goes to the log.
  Future<void> _settleHeld(_Held<D> held, {required bool commit}) async {
    if (held.settled) return;
    held.settled = true;
    final work = held.work;
    final settled = commit ? await work.commit() : await work.rollback();
    if (settled case Fail(:final issues)) {
      _logger.error(
        'The work of a stream did not settle.',
        fields: {
          'requestId': held.request.meta.requestId,
          'workId': work.id,
          'issues': _logger.redaction.codes(issues),
        },
      );
    }
  }

  /// Rolls back the held work of the request of [trace] if the final [response] does not send its stream.
  ///
  /// An interceptor can replace the body, and the safety net replaces a response with an unsafe header. Then no
  /// client reads the stream, so the work does not settle at the end of the stream.
  Future<void> _dropHeld(TraceRecorder trace, RawResponse response) async {
    final held = _held[trace];
    if (held == null || held.started || identical(response.body.stream, held.stream)) return;
    await _settleHeld(held, commit: false);
  }

  /// Asks the commit policy of [route], or of the app, about the response in [handled]. Records the source of the
  /// policy in the [trace].
  bool _commits(Route<Object?, D> route, Handled handled, RequestContext? ctx, TraceRecorder trace) {
    final settlement = Settlement(
      status: handled.response.status,
      endpoint: route.endpoint,
      issues: _issuesOf(handled.trace),
      ctx: ctx,
    );
    trace.note('settle.policy', route.commitWhen == null ? 'app' : 'route');
    return (route.commitWhen ?? commitWhen)(settlement);
  }

  /// Gives the state of each effect in [records], for `Handled.effects`.
  ///
  /// If the request did not commit, each effect is discarded. Else an outbox effect is stored, and an eager effect or
  /// an `afterCommit` effect waits for the work after the response.
  List<SettledEffect> _settled(List<RecordedEffect> records, {required bool committed}) => [
    for (final record in records)
      if (effectRegistry.routeFor(record.effect) case final route)
        SettledEffect._(
          record,
          route?.delivery,
          eager: route?.eager ?? false,
          status: switch (route) {
            _ when !committed || route == null => .discarded,
            EffectRoute(delivery: EffectDelivery.outbox, eager: false) => .stored,
            _ => .pending,
          },
        ),
  ];

  /// Gives an `Unexpected` issue if a route with no unit of work recorded an outbox effect, or `null`.
  Issues? _outboxWithNoWork(List<RecordedEffect> records) {
    if (!records.any((record) => effectRegistry.routeFor(record.effect)!.delivery == .outbox)) return null;
    return Issues.single(
      Unexpected(StateError('The route has no unit of work, so it cannot add an outbox effect. Give it a work.')),
    );
  }

  /// Gives the origin of the effects of [request]: the request, the endpoint of [route], the caller of [ctx],
  /// and the span of [trace].
  EffectOrigin _originOf(RawRequest request, Route<Object?, D> route, RequestContext? ctx, TraceRecorder trace) =>
      .request(
        id: request.meta.requestId,
        endpoint: route.endpoint.name,
        logger: _requestLogger(request),
        traceId: request.meta.traceId,
        traceparent: trace.span.traceparent,
        tracestate: trace.span.tracestate,
        subject: ctx?.identity?.subject,
        deadline: request.meta.deadline,
      );

  /// Marks each of the [left] effects as failed, because the deadline of the [request] passed. The relay delivers
  /// them.
  void _skipLate(RawRequest request, List<SettledEffect> left) {
    for (final skipped in left) {
      skipped._status = .failed;
    }
    _logger.warn(
      'The deadline passed before the eager effects were delivered. The relay delivers them.',
      fields: {
        'requestId': request.meta.requestId,
        'effectIds': [for (final skipped in left) skipped.record.effectId],
      },
    );
  }

  /// Delivers each eager outbox effect in [settled], one at a time. Each effect gets its own work from [unit].
  ///
  /// This is the after-response work of the request. For each effect, this method does these steps:
  ///
  /// 1. Begins a work.
  /// 2. Runs the handler of the effect with the dependencies of the work.
  /// 3. If the handler gives `Pass`, records the entry as delivered in the outbox, and commits the work.
  ///
  /// If a step fails or throws, the work rolls back and the app writes a warning to the log. The entry stays
  /// pending, and the relay delivers it later.
  ///
  /// If the deadline of the request passed, this method does not start the next effect. The remaining entries stay
  /// pending for the relay. For example, a Lambda runtime stops to wait before the deadline, and the work can then

  /// continue in a later invocation. This method does not throw.
  Future<void> _dispatch(
    List<SettledEffect> settled,
    UnitOfWork<R, D> unit,
    R root,
    RawRequest request,
    SpanContext span,
  ) async {
    for (final (index, effect) in settled.indexed) {
      if (request.meta.deadline case final deadline? when !DateTime.now().toUtc().isBefore(deadline)) {
        _skipLate(request, settled.skip(index).toList());
        return;
      }
      final record = effect.record;
      final route = effectRegistry.routeFor(record.effect)!;
      Work<D>? open;
      Object? failure;
      try {
        switch (await unit.begin(root, requestId: request.meta.requestId)) {
          case Fail(:final issues):
            failure = _logger.redaction.codes(issues);
          case Pass(value: final begun):
            open = begun;
            final ctx = EffectContext(
              effectId: record.effectId,
              type: route.name,
              requestId: request.meta.requestId,
              traceId: request.meta.traceId,
              traceparent: span.traceparent,
              tracestate: span.tracestate,
              recordedAt: record.recordedAt,
              deadline: request.meta.deadline,
              logger: _requestLogger(request),
            );
            final done = await Work.runIn(begun, () async {
              if (await route.handle(record.effect, ctx, begun.deps) case Fail(:final issues)) {
                return Fail<void>(issues);
              }
              return _outbox!(begun.deps).delivered(record.effectId);
            }, onRefused: (work, refusal) => _logRefused(request, work, refusal));
            if (done case Fail(:final issues)) {
              failure = _logger.redaction.codes(issues);
            } else {
              // A work that tried to commit does not roll back.
              open = null;
              if (await begun.commit() case Fail(:final issues)) failure = _logger.redaction.codes(issues);
            }
        }
      } on Object catch (error) {
        failure = '$error';
      }
      if (open != null) {
        try {
          await open.rollback();
        } on Object catch (error) {
          failure = failure == null ? 'rollback: $error' : '$failure; rollback: $error';
        }
      }
      effect._status = failure == null ? .delivered : .failed;
      if (failure == null) continue;
      _logger.warn(
        'An eager effect was not delivered after the response. The relay delivers it.',
        fields: {
          'requestId': request.meta.requestId,
          'effectId': record.effectId,
          'type': route.name,
          'failure': failure,
        },
      );
    }
  }

  /// Runs the handler of each effect in [settled], one at a time, with the dependencies outside the unit of work.
  ///
  /// This is the after-response work of the request. It is best effort. If a handler gives a `Fail` or throws, the
  /// app writes an error to the log and drops the effect. This method does not throw.
  Future<void> _deliver(List<SettledEffect> settled, R root, RawRequest request, EffectOrigin origin) {
    final byId = {for (final effect in settled) effect.record.effectId: effect};
    return _settler.deliver(
      origin,
      [for (final effect in settled) effect.record],
      deps: () => _effectDeps!(root),
      thrown: (error, stackTrace) => _logThrown(request, error, stackTrace, afterResponse: true),
      settled: (record, {required delivered}) => byId[record.effectId]!._status = delivered ? .delivered : .failed,
    );
  }

  /// Writes a call that a work refused to the log as an error, with the id of the work and of the [request].
  ///
  /// The [request] is the request of the zone of the call. For `WorkMismatch`, it is not the request of the work.
  void _logRefused(RawRequest request, Work<Object?> work, IssueKind refusal) {
    _logger.error(
      'A store used a unit of work that is closed or that is not of its request.',
      fields: {'requestId': request.meta.requestId, 'workId': work.id, 'issue': refusal.code},
    );
  }

  /// Rolls back the work [begun], and records the step in the [trace].
  ///
  /// If the rollback fails, the app writes an error to the log. The response does not change.
  Future<void> _rollback(Work<D> begun, RawRequest request, TraceRecorder trace) async {
    final rolledBack = await begun.rollback();
    trace.work(.rollback, workId: begun.id, issues: rolledBack.issuesOrNull);
    if (rolledBack case Fail(:final issues)) {
      _logger.error(
        'The unit of work did not roll back. The response does not change.',
        fields: {'requestId': request.meta.requestId, 'workId': begun.id, 'issues': _logger.redaction.codes(issues)},
      );
    }
  }

  /// Adds the [pending] operations to the store of [deps]. If the app has no store, gives a `Fail`.
  Future<Checked<void>> _addOperations(D deps, List<StoredOperation> pending) async {
    final make = operationsBuilder;
    if (make == null) return Fail(Issues.single(const Required(), at: IssuePath.root / 'operations'));
    final store = make(deps);
    for (final operation in pending) {
      if (await store.create(operation) case Fail(:final issues)) return Fail(issues);
    }
    return Checked.ok;
  }
}
