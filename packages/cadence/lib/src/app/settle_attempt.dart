part of 'app.dart';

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
      trace: trace,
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
      Handled(
        RawResponse(status: response.status, headers: response.headers, body: body),
        handled.trace,
        socket: handled.socket,
      ),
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
      await app._undo(begun, request);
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
      socket: settled.handled.socket,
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
