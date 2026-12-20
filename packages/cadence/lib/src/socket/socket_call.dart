part of 'socket_runner.dart';

/// The connection of a call, and the route of its endpoint.
typedef _Target<D> = ({SocketConnection connection, Route<Object?, D> route});

/// The target of a call, and the deadline of the call.
typedef _Timed<D> = (_Target<D>, DateTime);

/// The body of a call in a unit of work.
typedef _Body = Future<Checked<void>> Function(SocketHandler<Object?, Object?, Object?> handler, SocketContext ctx);

/// One message or one close of a socket.
final class _SocketCall<R, D> {
  _SocketCall(this.runner, this.kind, this.id, {this.runtime}) : started = runner.app.clock.now();

  final SocketRunner<R, D> runner;
  final String kind;
  final ConnectionId id;

  /// The deadline of the runtime, or `null` if the runtime has none.
  final DateTime? runtime;

  final DateTime started;
  final String callId = ulid();
  final SpanContext span = SpanContext.of(null);

  App<R, D> get app => runner.app;

  /// Finds the connection and its route. Gives `null` if the store has no such connection.
  Future<Checked<_Target<D>?>> find() async {
    final store = app.connections;
    if (store == null) return Fail(Issues.single(const Required(), at: IssuePath.root / 'sockets' / 'store'));
    return switch (await _guard(() => store.find(id))) {
      Pass(value: final connection?) => _routeOf(connection),
      Pass(value: null) => const Pass(null),
      Fail(:final issues) => Fail(issues),
    };
  }

  Checked<_Target<D>?> _routeOf(SocketConnection connection) {
    for (final route in app.routes) {
      if (route.endpoint.isSocket && route.endpoint.name == connection.endpoint) {
        return Pass((connection: connection, route: route));
      }
    }
    return Fail(Issues.single(NotFound('endpoint ${connection.endpoint}')));
  }

  Fail<void> notOpen() =>
      Fail(Issues.single(const NotFound('connection'), hint: Because('The connection $id is not open.')));

  /// Reads the [text] with the `In` contract, then runs the handler.
  Future<Checked<void>> runMessage(_Target<D> target, String text) async => switch (_read(target, text)) {
    Pass(value: final message) => await inWork(target, (handler, ctx) => _onMessage(handler, ctx, message)),
    Fail(:final issues) => Fail(issues),
  };

  /// Decodes the [text] with the JSON codec of the app, then parses it with the `In` contract and the contract policy.
  ///
  /// Thus a message has the limits of a JSON body. The codec limits the values, the keys of each object, the depth and
  /// the duplicate keys. The policy of the app limits the parse.
  Checked<Object?> _read(_Target<D> target, String text) {
    final bytes = utf8.encode(text);
    final limit = app.security.limits.sockets.messageBytes;
    if (bytes.length > limit) return Fail(Issues.single(PayloadTooLarge(limit)));
    final context = ParseContext(policy: app.contracts);
    return app.codecs
        .forContentType('application/json')
        .andThen((codec) => codec.decode(bytes))
        .andThen((data) => target.route.endpoint.socket!.incoming.parse(data, context: context));
  }

  /// Runs the [body] in a new unit of work, commits, and sends the effects after the commit.
  ///
  /// If the body gives a `Fail` or throws, the work rolls back. If the work fails as a concurrent update, runs the
  /// [body] again in a new work, while the retry policy of the unit allows it.
  Future<Checked<void>> inWork(_Target<D> target, _Body body) => _guard(() async {
    final unit = app.work;
    final at = _deadlineOf(target.route.endpoint);
    if (unit == null || unit is NoUnitOfWork) return _unbound((target, at), body, app.unbound);
    final options = _optionsOf(target.route, at);
    if (options.scope == .none) return _unbound((target, at), body, unit.unbound ?? app.unbound);
    for (var attempt = 1; ; attempt++) {
      final ran = await _attempt((target, at), body, (unit, options));
      if (attempt >= unit.retry.attempts || !isConcurrentUpdate(ran.issuesOrNull)) return ran;
      await Future<void>.delayed(unit.retry.backoff.delay(attempt));
    }
  });

  /// Gives the options of the work: the options of the [route] over the defaults of the app.
  ///
  /// The open is a `GET`, but a message can write. So the work is read-only only if the route or the app asks for it.
  WorkOptions _optionsOf(Route<Object?, D> route, DateTime deadline) => .resolve(
    route: route.work,
    app: app.workDefaults,
    method: .post,
    deadline: deadline,
    now: DateTime.now().toUtc(),
  );

  /// The deadline of the call: the time now plus the timeout of the [endpoint], or the deadline of the [runtime] if it
  /// comes first.
  DateTime _deadlineOf(Endpoint<Object?> endpoint) {
    final own = DateTime.now().toUtc().add(app.security.limits.timeoutsOf(endpoint).request!);
    return switch (runtime) {
      final runtime? when runtime.isBefore(own) => runtime,
      _ => own,
    };
  }

  /// Runs the [body] one time in a new work [of] the unit, with the options.
  Future<Checked<void>> _attempt(_Timed<D> timed, _Body body, (UnitOfWork<R, D>, WorkOptions) of) async {
    final (unit, options) = of;
    final begun = await unit.begin(app.root, requestId: callId, options: options);
    if (begun case Fail(:final issues)) return Fail(issues);
    final opened = begun.valueOrNull!;
    final effects = Effects(clock: app.clock.now);
    final settled = await _settled(opened, () => _run(timed, (opened.deps, effects), body));
    if (settled is Pass<void>) await _deliver(timed.$1, effects.records);
    return settled;
  }

  /// Runs the [body] in the [opened] work, then commits the work.
  ///
  /// If the body gives a `Fail` or throws, the work rolls back before the result. Thus the transaction of the work does
  /// not stay open. If the work did not commit, the `Work.onRollback` actions run.
  Future<Checked<void>> _settled(Work<D> opened, Future<Checked<void>> Function() body) async {
    final ran = await _guard(() => Work.runIn(opened, body));
    final settled = ran is Pass<void> ? await _guard(opened.commit) : ran;
    if (settled is Fail<void>) await _undo(opened, rollback: ran is Fail<void>);
    return settled;
  }

  /// Rolls back the [work] if [rollback] is `true`, then runs its `Work.onRollback` actions.
  ///
  /// A failure goes to the log. The result of the call does not change.
  Future<void> _undo(Work<D> work, {required bool rollback}) async {
    final rolledBack = rollback ? await _guard(work.rollback) : Checked.ok;
    final failed = await runRollbackActions(work);
    if (rolledBack is Pass<void> && failed == 0) return;
    final logger = app.observability.logger();
    logger.error(
      'The work of a socket did not roll back fully.',
      fields: {
        'connectionId': id,
        'callId': callId,
        if (rolledBack case Fail(:final issues)) 'issues': logger.redaction.codes(issues),
        if (failed > 0) 'failedActions': failed,
      },
    );
  }

  /// Runs the [body] with no work, with the dependencies that [make] gives.
  Future<Checked<void>> _unbound(_Timed<D> timed, _Body body, D Function(R root)? make) async {
    if (make == null) return Fail(Issues.single(const Required(), at: IssuePath.root / 'unbound'));
    final effects = Effects(clock: app.clock.now);
    final ran = await _run(timed, (make(app.root), effects), body);
    if (ran case Pass()) await _deliver(timed.$1, effects.records);
    return ran;
  }

  /// Calls the handler before the deadline, then checks the effects and appends the effects of the outbox.
  Future<Checked<void>> _run(_Timed<D> timed, (D, Effects) made, _Body body) async {
    final ((target, deadline), (deps, effects)) = (timed, made);
    final handler = target.route.create(deps);
    if (handler is! SocketHandler<Object?, Object?, Object?>) return Fail(Issues.single(const Internal()));
    final ctx = SocketContext(
      connection: target.connection,
      effects: effects,
      clock: app.clock,
      trace: span,
      deadline: deadline,
    );
    final ran = await _beforeDeadline(deadline, () => body(handler, ctx));
    if (ran is Fail<void>) return ran;
    if (runner._settler.check(.request, effects.records) case final issues?) return Fail(issues);
    return _append(deps, _origin(target), effects.records);
  }

  /// Gives the result of [run], or a `Fail` with `DeadlineExceeded` if the [deadline] passes first.
  ///
  /// The engine cannot stop [run]. If it throws after the deadline, the exception goes to the log.
  Future<Checked<void>> _beforeDeadline(DateTime deadline, Future<Checked<void>> Function() run) {
    final running = _guard(run);
    final left = deadline.difference(DateTime.now().toUtc());
    return running.timeout(
      left.isNegative ? .zero : left,
      onTimeout: () {
        unawaited(running.then(_logQuietly));
        return Fail(Issues.single(const DeadlineExceeded()));
      },
    );
  }

  /// Writes the exceptions of the [result] to the log. If the log throws, drops the record.
  void _logQuietly(Checked<void> result) {
    try {
      _logThrown(result);
    } on Object {
      // Drop the log record. It must not stop the socket.
    }
  }

  Future<Checked<void>> _append(D deps, EffectOrigin origin, List<RecordedEffect> records) async {
    final envelopes = runner._settler.envelopes(origin, records);
    if (envelopes case Pass(value: final found) when found.isNotEmpty) {
      final outbox = app.outbox;
      if (outbox == null) return Fail(Issues.single(const Required(), at: IssuePath.root / 'outbox'));
      return outbox(deps).append(found);
    }
    return envelopes.map((_) {});
  }

  Future<void> _deliver(_Target<D> target, List<RecordedEffect> records) async {
    final make = app.unbound;
    if (make == null) return;
    await runner._settler.deliver(
      _origin(target),
      records,
      deps: () => make(app.root),
      thrown: (error, _) => app.observability.logger().error(
        'An effect handler failed after the commit. The engine dropped the effect.',
        fields: {'connectionId': id, 'failure': '$error'},
      ),
    );
  }

  EffectOrigin _origin(_Target<D> target) => EffectOrigin.request(
    id: callId,
    endpoint: target.connection.endpoint,
    logger: app.observability.logger(),
    traceId: span.traceId,
    traceparent: span.traceparent,
    subject: target.connection.subject,
  );

  /// Removes the connection from the store.
  Future<Checked<void>> remove() async {
    final store = app.connections;
    if (store == null) return Checked.ok;
    return _guard(() => store.remove(id));
  }

  /// Sends the `error` message with the problem of the [issues] to the client.
  ///
  /// The JSON codec writes the message. If the codec cannot write it, the method sends nothing.
  Future<void> sendError(Issues issues) async {
    final sender = app.socketSender;
    if (sender == null) return;
    final problem = Problem.toData(
      issues,
      requestId: callId,
      messages: app.messages,
      showInternal: app.security.problems == .internal,
      namespace: app.namespace,
    );
    if (socketText({'type': 'error', 'problem': problem}) case Pass(value: final text)) {
      await _guard(() => sender.send(id, text));
    }
  }

  /// Records the span of the call, writes each exception to the log, and gives the [result].
  Checked<void> finish(Checked<void> result) {
    try {
      app.observability.spans.record(_spanOf(result));
      _logThrown(result);
    } on Object {
      // Drop the span and the log record. They must not stop the socket.
    }
    return result;
  }

  /// Writes each `Unexpected` of the [result] to the log as an error, as the safety net of HTTP does.
  ///
  /// The record has the `callId`, which the client gets as the `requestId` of the problem.
  void _logThrown(Checked<void> result) {
    for (final Issue(kind: thrown) in result.issuesOrNull ?? const <Issue>[]) {
      if (thrown is! Unexpected) continue;
      app.observability.logger().error(
        'The socket handler threw an exception. Return failures as values.',
        fields: {
          'handler.threw': true,
          'connectionId': id,
          'callId': callId,
          'event': kind,
          'errorType': thrown.error.runtimeType.toString(),
          'error': _textOf(thrown.error),
          if (thrown.stackTrace case final stackTrace?) 'stackHash': SafetyNet.hashOf(stackTrace),
          if (thrown.stackTrace case final stackTrace?) 'stackTrace': _textOf(stackTrace),
        },
      );
    }
  }

  Span _spanOf(Checked<void> result) => Span(
    name: 'cadence.socket $kind',
    kind: .server,
    traceId: span.traceId,
    spanId: span.spanId,
    start: started,
    end: app.clock.now(),
    error: result.isFail,
    attributes: {
      'cadence.connection_id': id,
      if (result case Fail(:final issues)) 'cadence.issue_codes': app.observability.logger().redaction.codes(issues),
    },
  );
}

/// The text of [value]. If `toString` throws, gives a text with the type of [value].
String _textOf(Object value) {
  try {
    return value.toString();
  } on Object {
    return 'a ${value.runtimeType} that has no text';
  }
}

/// Calls [body], and gives a `Fail` with `Unexpected` if it throws.
Future<Checked<T>> _guard<T>(Future<Checked<T>> Function() body) async {
  try {
    return await body();
  } on Object catch (error, stackTrace) {
    return Fail(Issues.single(Unexpected(error, stackTrace)));
  }
}
