part of 'app.dart';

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
