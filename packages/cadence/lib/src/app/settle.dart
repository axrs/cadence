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

  /// The stream that settles the work when it ends. The engine sets it one time, after it makes the held work.
  late final Stream<List<int>> stream;

  /// The phase of the work: it waits for a listener, a listener reads the [stream], or the work settled.
  _HeldPhase phase = .waiting;
}

/// The phase of a held work.
enum _HeldPhase { waiting, reading, settled }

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

/// The error of a stream response with effects. A stream cannot record effects.
final _streamWithEffects = StateError('A stream cannot record effects.');

/// One attempt of a request in the work [begun]: the run of the handler, the settle step and the rollback.
final class _Attempt<R, D> {
  _Attempt(
    this.app,
    this.exchange,
    this.route, {
    required this.accept,
    required this.begun,
    required this.deadline,
  });

  final App<R, D> app;
  final Exchange<R> exchange;
  final Route<Object?, D> route;
  final AcceptHeader accept;
  final Work<D> begun;
  final DateTime deadline;

  /// The context that the request opened, if it got so far.
  final List<RequestContext> _opened = [];

  /// The claims of the idempotency key, if the request made one. The last claim is current: it has the response
  /// to keep, after the engine sends the response.
  final List<_KeyClaim> _claims = [];

  /// Has [begun] when the work commits or the engine holds it for a stream. Then the work does not roll back.
  final Set<Work<D>> _committing = {};

  RawRequest get request => exchange.request;
  TraceRecorder get trace => exchange.trace;
  RequestContext? get ctx => _opened.lastOrNull;
  _KeyClaim? get claim => _claims.lastOrNull;
  bool get committed => _committing.isNotEmpty;

  /// Runs the attempt. Gives the result, and `true` if the work failed as a concurrent update and did not commit.
  ///
  /// If the work did not commit, it rolls back, also if the request or the policy throws.
  Future<(Handled, bool)> run(UnitOfWork<R, D> unit) async {
    final _AttemptEnd end;
    try {
      end = await _settle();
    } finally {
      if (!committed) await _rollback();
    }
    return switch (end) {
      _Stopped(:final handled, :final again) => (handled, again),
      final _Settled settled => _finish(settled, unit),
    };
  }

  /// Runs the request before the deadline, then commits, holds or discards the work.
  ///
  /// After the deadline, the handler can still run. The work rolls back, so a later store call is refused.
  Future<_AttemptEnd> _settle() async {
    final processed = await _process();
    final records = ctx?.effects.records ?? const <RecordedEffect>[];
    final discarded = app._settled(records, committed: false);
    final handled = processed ?? app._timedOut(request, trace, accept: accept, deadline: deadline);
    // A `HEAD` response has no body, so the client does not read the stream. Then the work settles now.
    if (processed != null && processed.streamed) {
      if (records.isNotEmpty) return _fail(Issues.single(Unexpected(_streamWithEffects)), discarded);
      if (request.method != HttpMethod.head) return _hold(handled);
    }
    if (processed != null &&
        !(app._explaining[trace] ?? false) &&
        app._commits(route, handled, ctx: ctx, trace: trace)) {
      return _commit(handled, records, discarded);
    }
    if (records.isNotEmpty) trace.note('effects.discarded', records.length);
    trace.visit(.settle, .no);
    return _Settled(handled, effects: discarded);
  }

  /// Runs the request in the work, before the deadline. Gives `null` if the deadline passes first.
  Future<Handled?> _process() => Work.runIn(
    begun,
    () => app._beforeDeadline(
      deadline,
      request,
      () => app._processWith(
        exchange,
        route,
        accept,
        deps: begun.deps,
        opened: _opened.add,
        claimed: _claims.add,
      ),
    ),
    onRefused: (work, refusal) => app._logRefused(request, work, refusal),
  );

  /// Keeps the work open while the client reads the stream. The items read the stores while the client reads the
  /// body, so the work settles when the stream ends.
  _Settled _hold(Handled handled) {
    _committing.add(begun);
    trace
      ..note('work.held', 'stream')
      ..visit(.settle, .yes);
    final response = handled.response;
    final held = app._held[trace] = _Held(begun, request);
    final body = EncodedBody.stream(
      held.stream = app._heldFor(response.body.stream!, held),
      contentType: response.body.contentType,
      fixesMediaType: response.body.fixesMediaType,
    );
    return _Settled(
      Handled(RawResponse(status: response.status, headers: response.headers, body: body), handled.trace),
    );
  }

  /// Adds the effects, the operations and the key in the work, and commits it.
  ///
  /// A failure in the settle step keeps nothing. The response becomes a `500`, or the request runs again.
  Future<_AttemptEnd> _commit(Handled handled, List<RecordedEffect> records, List<SettledEffect> discarded) async {
    if (app._settler.check(.request, records) case final issues?) return _fail(issues, discarded, sent: _settleFailed);
    if (await _append(records) case Fail(:final issues)) return _fail(issues, discarded);
    if (await _addPending(records) case Fail(:final issues)) return _fail(issues, discarded);
    if (await _settleClaim() case Fail(:final issues)) return _fail(issues, discarded);
    _committing.add(begun);
    final commit = await begun.commit();
    trace.work(.commit, workId: begun.id, issues: commit.issuesOrNull);
    if (commit case Fail(:final issues)) {
      if (claim case final claim?) await _release(claim, trace);
      return _fail(issues, discarded, again: _isConcurrentUpdate(issues));
    }
    trace.visit(.settle, .yes);
    return _committed(handled, records);
  }

  /// Adds the outbox effects in the work, so that they commit with the data.
  Future<Checked<void>> _append(List<RecordedEffect> records) async =>
      switch (app._settler.envelopes(app._originOf(request, route, ctx: ctx, trace: trace), records)) {
        Pass(value: final envelopes) when envelopes.isEmpty => Checked.ok,
        Pass(value: final envelopes) => await Work.runIn(begun, () async {
          trace.note('effects.appended', envelopes.length);
          return app._outbox!(begun.deps).append(envelopes);
        }),
        Fail(:final issues) => Fail<void>(issues),
      };

  /// Adds the pending operations in the work, so that a client can read them as soon as it gets the response.
  Future<Checked<void>> _addPending(List<RecordedEffect> records) async {
    final pending = _pendingOperations(records, ctx);
    if (pending.isEmpty) return Checked.ok;
    final added = await Work.runIn(begun, () => app._addOperations(begun.deps, pending));
    if (added is Pass) trace.note('operations.added', pending.length);
    return added;
  }

  /// Completes or releases the idempotency key in the work, so that it commits with the data.
  Future<Checked<void>> _settleClaim() async {
    final claim = this.claim;
    if (claim == null) return Checked.ok;
    final settled = await Work.runIn(begun, claim.settle);
    trace.note('idempotency.settle', claim.response == null ? 'released' : 'completed');
    return settled;
  }

  /// Gives the effects that the engine delivers after the response: the eager outbox effects and the `afterCommit`
  /// effects. The relay delivers the other outbox effects, and each eager effect that the engine did not deliver.
  _Settled _committed(Handled handled, List<RecordedEffect> records) {
    final settled = app._settled(records, committed: true);
    final eager = [
      for (final effect in settled)
        if (effect.delivery == .outbox && effect.eager) effect,
    ];
    final delivered = [
      for (final effect in settled)
        if (effect.delivery == .afterCommit) effect,
    ];
    if (eager.isNotEmpty) trace.note('effects.eager', eager.length);
    if (delivered.isNotEmpty) trace.note('effects.delivered', delivered.length);
    return _Settled(handled, effects: settled, eager: eager, delivered: delivered);
  }

  /// Stops the attempt with a `500` for the [issues] of the settle step, with the [discarded] effects.
  ///
  /// The response shows [sent] in place of the [issues], if given.
  _Stopped _fail(Issues issues, List<SettledEffect> discarded, {Issues? sent, bool again = false}) {
    trace.visit(.settle, .fail, issues: issues);
    final rejected = app._reject(request, trace, sent ?? issues, at: .settle, accept: accept, status: 500);
    return _Stopped(rejected.withEffects(discarded), again: again);
  }

  /// Rolls back the work. Then releases the key, so that the client can send the same key again. A store that
  /// claimed the key in the transaction does nothing here.
  Future<void> _rollback() async {
    await app._rollback(begun, request, trace);
    if (claim case final claim?) await _release(claim, trace);
  }

  /// Makes the trace again, so that it has the steps of the settle step, and adds the work after the response.
  (Handled, bool) _finish(_Settled settled, UnitOfWork<R, D> unit) {
    final result = settled.handled.trace;
    final handled = Handled(
      settled.handled.response,
      trace.finish(status: result.status, terminalNode: result.terminalNode),
      afterResponse: _afterResponse(settled, unit),
      effects: settled.effects,
    );
    return (handled, !committed && _isConcurrentUpdate(_issuesOf(result)));
  }

  /// Gives the work after the response: the dispatch of the eager effects and the delivery of the other effects.
  Future<void> Function()? _afterResponse(_Settled settled, UnitOfWork<R, D> unit) {
    final (eager, delivered) = (settled.eager, settled.delivered);
    if (eager.isEmpty && delivered.isEmpty) return null;
    return () async {
      await app._dispatch(unit, eager, at: (root: exchange.root, request: request, span: trace.span));
      if (delivered.isEmpty) return;
      await app._deliver(
        exchange.root,
        request,
        delivered,
        origin: app._originOf(request, route, ctx: ctx, trace: trace),
      );
    };
  }
}

/// The end of the settle step of an attempt.
sealed class _AttemptEnd {
  const _AttemptEnd(this.handled);

  /// The response of the attempt.
  final Handled handled;
}

/// A settle step that stopped with an error. The engine runs the request again if [again] is `true`.
final class _Stopped extends _AttemptEnd {
  const _Stopped(super.handled, {this.again = false});

  /// Whether the work failed as a concurrent update.
  final bool again;
}

/// A settle step that ended, with the [effects] of the response.
///
/// After the response, the engine dispatches the [eager] effects and delivers the [delivered] effects.
final class _Settled extends _AttemptEnd {
  const _Settled(super.handled, {this.effects = const [], this.eager = const [], this.delivered = const []});

  final List<SettledEffect> effects;
  final List<SettledEffect> eager;
  final List<SettledEffect> delivered;
}

/// The root, the request and the span of the dispatch of the eager effects of a request.
typedef _DispatchAt<R> = ({R root, RawRequest request, SpanContext span});

/// The delivery of one eager effect in its own work, after the response.
final class _Dispatch<R, D> {
  _Dispatch(this.app, this.unit, this.at);

  final App<R, D> app;
  final UnitOfWork<R, D> unit;
  final _DispatchAt<R> at;

  /// Delivers the effect of the [record] with its [route] in a new work. Gives `null` if the work committed, else
  /// the failure for the log.
  Future<Object?> deliver(RecordedEffect record, EffectRoute<D> route) async {
    final Work<D> begun;
    try {
      switch (await unit.begin(at.root, requestId: at.request.meta.requestId)) {
        case Fail(:final issues):
          return app._logger.redaction.codes(issues);
        case Pass(:final value):
          begun = value;
      }
    } on Object catch (error) {
      return '$error';
    }
    final (failure, committing) = await _deliverIn(begun, record, route);
    // A work that tried to commit does not roll back.
    return committing ? failure : _rolledBack(begun, failure);
  }

  /// Runs the handler in the work [begun], records the entry as delivered, and commits the work.
  ///
  /// Gives the failure, or `null`, and `true` if the work tried to commit.
  Future<(Object?, bool)> _deliverIn(Work<D> begun, RecordedEffect record, EffectRoute<D> route) async {
    try {
      final ctx = _contextOf(record, route.name);
      final done = await Work.runIn(begun, () async {
        if (await route.handle(record.effect, ctx, begun.deps) case Fail(:final issues)) return Fail<void>(issues);
        return app._outbox!(begun.deps).delivered(record.effectId);
      }, onRefused: (work, refusal) => app._logRefused(at.request, work, refusal));
      if (done case Fail(:final issues)) return (app._logger.redaction.codes(issues), false);
    } on Object catch (error) {
      return ('$error', false);
    }
    try {
      return switch (await begun.commit()) {
        Pass() => (null, true),
        Fail(:final issues) => (app._logger.redaction.codes(issues), true),
      };
    } on Object catch (error) {
      return ('$error', true);
    }
  }

  /// Rolls back the work [begun]. Gives the [failure], with the error of the rollback if there is one.
  Future<Object?> _rolledBack(Work<D> begun, Object? failure) async {
    try {
      await begun.rollback();
      return failure;
    } on Object catch (error) {
      return failure == null ? 'rollback: $error' : '$failure; rollback: $error';
    }
  }

  /// Gives the context of the handler of the effect of the [record], with the effect [type].
  EffectContext _contextOf(RecordedEffect record, String type) {
    final (request, span) = (at.request, at.span);
    return EffectContext(
      effectId: record.effectId,
      type: type,
      requestId: request.meta.requestId,
      traceId: request.meta.traceId,
      traceparent: span.traceparent,
      tracestate: span.tracestate,
      recordedAt: record.recordedAt,
      deadline: request.meta.deadline,
      logger: app._requestLogger(request),
    );
  }
}
