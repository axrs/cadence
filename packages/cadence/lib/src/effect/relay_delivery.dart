part of 'outbox_relay.dart';

/// The steps of [OutboxRelay] that deliver one entry in its own unit of work, and record its span.
extension _DeliverySteps<R, D> on OutboxRelay<R, D> {
  /// Delivers the [entry] with the [route]. Gives `_Delivered`, or `_Failed` with the issues.
  Future<_Delivery> _deliver(OutboxEntry entry, EffectRoute<D>? route, {required DateTime deadline}) async {
    switch (_decode(entry.envelope, route)) {
      case Fail(:final issues):
        return _Failed(issues, retryable: false);
      case Pass(value: (final route, final effect)):
        final (started, span) = (clock.now(), SpanContext.of(null));
        final ctx = _contextOf(entry, route.name, span: span, deadline: deadline);
        final (result, thrown) = await _handleIn(entry, (route, effect), ctx);
        _recordSpan(span, entry, started: started, failed: result is Fail);
        return switch (result) {
          Pass() => const _Delivered(),
          Fail(:final issues) => _Failed(issues, retryable: thrown || issues.every(_retryable)),
        };
    }
  }

  /// Gives the outbox [route] of the [envelope] and its parsed effect. A missing route, or Data that does not
  /// parse, gives a `Fail`.
  Checked<(EffectRoute<D>, Object)> _decode(EffectEnvelope envelope, EffectRoute<D>? route) {
    if (route == null || route.delivery != .outbox) {
      final missing = StateError('No outbox route has the name ${envelope.type}. Register the effect.');
      return Fail(Issues.single(Unexpected(missing)));
    }
    return route.decode(envelope.data).map((effect) => (route, effect));
  }

  /// Gives the context of the handler for the [entry] of the effect [type].
  EffectContext _contextOf(OutboxEntry entry, String type, {required SpanContext span, required DateTime deadline}) {
    final envelope = entry.envelope;
    return EffectContext(
      effectId: envelope.effectId,
      type: type,
      attempt: entry.attempt,
      requestId: envelope.requestId,
      traceId: envelope.traceId,
      traceparent: span.traceparent,
      recordedAt: envelope.recordedAt,
      deadline: deadline,
      logger: logger,
    );
  }

  /// Runs the handler of the [route] in a new work, and records the entry as delivered in the same work.
  ///
  /// Gives the result, and `true` if the handler threw. If another relay claimed the entry after the lease ended,
  /// the store refuses, and the work rolls back.
  Future<(Checked<void>, bool)> _handleIn(OutboxEntry entry, (EffectRoute<D>, Object) route, EffectContext ctx) async {
    final (handler, effect) = route;
    var thrown = false;
    final result = await _inWork(entry.envelope.requestId, (deps) async {
      try {
        if (await handler.handle(effect, ctx, deps) case Fail(:final issues)) return Fail<void>(issues);
      } on Object {
        thrown = true;
        rethrow;
      }
      return outbox(deps).delivered(entry.envelope.effectId, attempt: entry.attempt);
    });
    return (result, thrown);
  }

  /// Records the span of one delivery of the [entry] to [spans]. The span links to the span of the request.
  void _recordSpan(SpanContext span, OutboxEntry entry, {required DateTime started, required bool failed}) {
    try {
      spans.record(_spanOf(span, entry, started: started, failed: failed));
    } on Object {
      // Drop the span. A span must not stop the delivery.
    }
  }

  /// Gives the span of one delivery of the [entry].
  Span _spanOf(SpanContext span, OutboxEntry entry, {required DateTime started, required bool failed}) {
    final envelope = entry.envelope;
    final request = SpanContext.tryParse(envelope.traceparent);
    return Span(
      name: 'cadence.effect.deliver ${envelope.type}',
      kind: .producer,
      traceId: span.traceId,
      spanId: span.spanId,
      start: started,
      end: clock.now(),
      error: failed,
      attributes: {
        'cadence.effect': envelope.type,
        'cadence.effect_id': envelope.effectId,
        'cadence.attempt': entry.attempt,
        'cadence.request_id': envelope.requestId,
      },
      links: [if (request != null) SpanLink(request.traceId, request.spanId)],
    );
  }

  /// Runs [body] in a new work. If [body] gives `Pass`, commits the work. Else rolls back the work.
  ///
  /// If [body] throws, the work rolls back, and the result is `Fail` with `Unexpected`. This method does not throw.
  Future<Checked<T>> _inWork<T>(String requestId, Future<Checked<T>> Function(D deps) body) async {
    switch (await work.begin(root, requestId: requestId)) {
      case Fail(:final issues):
        return Fail(issues);
      case Pass(value: final begun):
        return _settle(begun, await _run(begun, body));
    }
  }
}

/// Whether a later attempt can pass after the [issue].
bool _retryable(Issue issue) => switch (issue.kind) {
  UpstreamFailed() || UpstreamTimedOut() || UpstreamUnavailable() || DeadlineExceeded() || Unavailable() => true,
  Conflict(:final reason) => reason == UnitOfWork.concurrentUpdate.reason,
  // An issue has many kinds, and an app adds its own. The other kinds share one answer.
  // ignore: avoid-wildcard-cases-with-sealed-classes
  _ => false,
};

/// Runs [body] in the work [begun]. If [body] throws, gives `Fail` with `Unexpected`.
Future<Checked<T>> _run<T, D>(Work<D> begun, Future<Checked<T>> Function(D deps) body) async {
  try {
    return await Work.runIn(begun, () => body(begun.deps));
  } on Object catch (error, stackTrace) {
    return Fail(Issues.single(Unexpected(error, stackTrace)));
  }
}

/// Commits the work [begun] if the [result] is a `Pass`. Else rolls back the work.
Future<Checked<T>> _settle<T, D>(Work<D> begun, Checked<T> result) async {
  try {
    if (result is Fail<T>) {
      await begun.rollback();
      return result;
    }
    return switch (await begun.commit()) {
      Fail(:final issues) => Fail(issues),
      Pass() => result,
    };
  } on Object catch (error, stackTrace) {
    return Fail(Issues.single(Unexpected(error, stackTrace)));
  }
}
