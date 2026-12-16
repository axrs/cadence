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

/// The steps of [App] that run an attempt, settle the unit of work and dispatch the effects.
extension _Settle<R, D> on App<R, D> {
  /// Runs one attempt of the request on its [route], in a new work of [unit].
  ///
  /// Gives the result, and `true` if the work failed as a concurrent update and did not commit. Then the engine can
  /// run the request again.
  Future<(Handled, bool)> _attempt(
    Exchange<R> exchange,
    Route<Object?, D> route,
    AcceptHeader accept, {
    required UnitOfWork<R, D> unit,
    required WorkOptions options,
    required DateTime deadline,
  }) async {
    final (request, trace) = (exchange.request, exchange.trace);
    switch (await unit.begin(exchange.root, requestId: request.meta.requestId, options: options)) {
      case Fail(:final issues):
        trace
          ..work(.begin, issues: issues)
          ..visit(.isServiceAvailable, .no, issues: issues);
        return (_reject(request, trace, issues, at: .isServiceAvailable, accept: accept, status: 503), false);
      case Pass(value: final begun):
        trace
          ..recordWork(begun.id)
          ..work(.begin, workId: begun.id);
        return _Attempt(this, exchange, route, accept: accept, begun: begun, deadline: deadline).run(unit);
    }
  }

  /// Gives the bytes of [body], and settles the work of [held] when the stream ends.
  ///
  /// If the stream ends normally, the work commits. If the client stops the stream, or the stream gives an error,
  /// the work rolls back. A failure of the settle step goes to the log, because the response is sent already.
  Stream<List<int>> _heldFor(Stream<List<int>> body, _Held<D> held) async* {
    if (held.phase == .waiting) held.phase = .reading;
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
    if (held.phase == .settled) return;
    held.phase = .settled;
    final work = held.work;
    final settled = commit ? await work.commit() : await work.rollback();
    if (!commit || settled is Fail) await _undo(work, held.request);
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
    if (held == null || held.phase != .waiting || identical(response.body.stream, held.stream)) return;
    await _settleHeld(held, commit: false);
  }

  /// Asks the commit policy of [route], or of the app, about the response in [handled]. Records the source of the
  /// policy in the [trace].
  bool _commits(
    Route<Object?, D> route,
    Handled handled, {
    required RequestContext? ctx,
    required TraceRecorder trace,
  }) {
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
  EffectOrigin _originOf(
    RawRequest request,
    Route<Object?, D> route, {
    required RequestContext? ctx,
    required TraceRecorder trace,
  }) => .request(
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
  Future<void> _dispatch(UnitOfWork<R, D> unit, List<SettledEffect> settled, {required _DispatchAt<R> at}) async {
    final request = at.request;
    for (final (index, effect) in settled.indexed) {
      if (request.meta.deadline case final deadline? when !DateTime.now().toUtc().isBefore(deadline)) {
        return _skipLate(request, settled.skip(index).toList());
      }
      final route = effectRegistry.routeFor(effect.record.effect)!;
      final failure = await _Dispatch(this, unit, at).deliver(effect.record, route);
      effect._status = failure == null ? .delivered : .failed;
      if (failure == null) continue;
      _logger.warn(
        'An eager effect was not delivered after the response. The relay delivers it.',
        fields: {
          'requestId': request.meta.requestId,
          'effectId': effect.record.effectId,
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
  Future<void> _deliver(R root, RawRequest request, List<SettledEffect> settled, {required EffectOrigin origin}) {
    final byId = {for (final effect in settled) effect.record.effectId: effect};
    return _settler.deliver(
      origin,
      [for (final effect in settled) effect.record],
      deps: () => _effectDeps!(root),
      thrown: (error, stackTrace) => _logThrown(request, error, stackTrace, afterResponse: true),
      settled: (record, {required delivered}) {
        if (byId[record.effectId] case final effect?) effect._status = delivered ? .delivered : .failed;
      },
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
    await _undo(begun, request);
    if (rolledBack case Fail(:final issues)) {
      _logger.error(
        'The unit of work did not roll back. The response does not change.',
        fields: {'requestId': request.meta.requestId, 'workId': begun.id, 'issues': _logger.redaction.codes(issues)},
      );
    }
  }

  /// Runs the `Work.onRollback` actions of the [work] that did not commit. A failed action goes to the log.
  Future<void> _undo(Work<D> work, RawRequest request) async {
    final failed = await runRollbackActions(work);
    if (failed == 0) return;
    _logger.error(
      'An action after the rollback failed. The change outside the transaction stays.',
      fields: {'requestId': request.meta.requestId, 'workId': work.id, 'failed': failed},
    );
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
