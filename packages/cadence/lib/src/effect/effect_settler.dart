/// The settlement of the effects of a request or of a job attempt.
library;

import 'package:cadence_contract/cadence_contract.dart';

import '../telemetry/logger.dart';
import 'effect_registry.dart';
import 'effects.dart';
import 'outbox_store.dart';

/// The kind of the origin of an effect.
enum EffectSource {
  /// A request recorded the effect.
  request,

  /// An attempt of a job recorded the effect.
  job,
}

/// The facts about the request or the job attempt that recorded a list of effects.
///
/// The settler writes these facts into each envelope, into each `EffectContext`, and into each record of the log.
final class EffectOrigin {
  /// Makes the origin of a request with the id [id] and the endpoint [endpoint].
  const EffectOrigin.request({
    required this.id,
    required this.endpoint,
    required this.logger,
    this.traceId,
    this.traceparent,
    this.tracestate,
    this.subject,
    this.deadline,
  }) : source = .request;

  /// Makes the origin of an attempt of the job [endpoint], with the id [id] of the job.
  const EffectOrigin.job({
    required this.id,
    required this.endpoint,
    required this.logger,
    this.traceId,
    this.traceparent,
    this.deadline,
  }) : source = .job,
       tracestate = null,
       subject = null;

  /// Whether a request or a job recorded the effects.
  final EffectSource source;

  /// The id of the request, or the id of the job. An envelope keeps it as its `requestId`.
  final String id;

  /// The name of the endpoint, or the name of the job. An envelope keeps it as its `endpoint`.
  final String endpoint;

  /// The id of the trace, or `null`.
  final String? traceId;

  /// The W3C `traceparent` of the span of the request or of the attempt, or `null`.
  final String? traceparent;

  /// The W3C `tracestate` of the span, or `null`.
  final String? tracestate;

  /// The subject of the caller, or `null` for an anonymous caller and for a job.
  final String? subject;

  /// The time when the request or the attempt must end, or `null`.
  final DateTime? deadline;

  /// The logger of the request or of the attempt. An effect handler gets it, and a failed delivery goes to it.
  final Logger logger;

  /// The fields of the origin in a record of the log.
  Map<String, Object?> get _fields => switch (source) {
    .request => {'requestId': id},
    .job => {'jobId': id, 'job': endpoint},
  };
}

/// Settles the effects that a request or a job attempt recorded. The app and the `JobRunner` use the same settler.
///
/// The settlement has three steps:
///
/// 1. [check] refuses the effects that the engine cannot keep.
/// 2. [envelopes] gives an envelope for each outbox effect. The caller adds them in the unit of work.
/// 3. After the commit, [deliver] gives each `afterCommit` effect to its handler.
///
/// The methods do not throw.
final class EffectSettler<D> {
  /// Makes the settler with the effect routes [registry] and the limit [maxEffects].
  const EffectSettler(this.registry, {this.maxEffects = defaultMaxEffects});

  /// The default maximum number of effects of one request or one job attempt.
  static const defaultMaxEffects = 1000;

  /// The effect routes of the app.
  final EffectRegistry<D> registry;

  /// The maximum number of effects that one request or one job attempt can record.
  final int maxEffects;

  /// Gives the issues of the [records] that the engine cannot keep, or `null`.
  ///
  /// If there are more than [maxEffects] records, gives `TooLarge` (items) at `/effects`. Thus one request or one
  /// attempt does not write a very large transaction. Else gives an `UnregisteredEffect` for each type in [records]
  /// that has no route.
  Issues? check(List<RecordedEffect> records, EffectSource source) {
    if (records.length > maxEffects) {
      return Issues.single(
        TooLarge(Bound(measure: .items, limit: maxEffects)),
        at: IssuePath.root / 'effects',
        hint: Because(switch (source) {
          .request => 'The request recorded ${records.length} effects. Enqueue the work in a job.',
          .job => 'The attempt recorded ${records.length} effects. Enqueue the work in more jobs.',
        }),
      );
    }
    final types = {
      for (final record in records)
        if (registry.routeFor(record.effect) == null) record.effect.runtimeType,
    };
    return Issues.tryOf([for (final type in types) Issue(UnregisteredEffect(type))]);
  }

  /// Gives an envelope for each outbox effect in [records], in the sequence of the records.
  ///
  /// Each route of [records] must exist. Call [check] first. If the Data of an effect does not parse with its
  /// contract, gives `Fail` with each `ContractViolation`.
  Checked<List<EffectEnvelope>> envelopes(List<RecordedEffect> records, EffectOrigin origin) {
    final envelopes = <EffectEnvelope>[];
    final issues = <Issue>[];
    for (final record in records) {
      final route = registry.routeFor(record.effect)!;
      if (route.delivery != .outbox) continue;
      switch (route.encode(record.effect)) {
        case Fail(issues: final failed):
          issues.addAll(failed);
        case Pass(value: final data):
          envelopes.add(
            EffectEnvelope(
              effectId: record.effectId,
              type: route.name,
              data: data,
              eager: route.eager,
              orderingKey: route.orderingKeyOf(record.effect),
              requestId: origin.id,
              traceId: origin.traceId,
              traceparent: origin.traceparent,
              subject: origin.subject,
              endpoint: origin.endpoint,
              recordedAt: record.recordedAt,
            ),
          );
      }
    }
    if (Issues.tryOf(issues) case final found?) return Fail(found);
    return Pass(envelopes);
  }

  /// Gives each `afterCommit` effect in [records] to its handler, one at a time. The other effects stay.
  ///
  /// The handlers get the dependencies from [dependencies], outside the unit of work. This is best effort. If a
  /// handler gives a `Fail` or throws, the logger of [origin] writes an `error` record, and the effect is dropped.
  ///
  /// The settler calls [settled] with each effect that it tried, and `true` if the handler gave `Pass`. If
  /// [dependencies] throws, each effect fails, and the settler gives the error to [thrown]. This method does not
  /// throw.
  Future<void> deliver(
    List<RecordedEffect> records,
    EffectOrigin origin, {
    required D Function() dependencies,
    required void Function(Object error, StackTrace stackTrace) thrown,
    void Function(RecordedEffect record, {required bool delivered})? settled,
  }) async {
    final delivered = [
      for (final record in records)
        if (registry.routeFor(record.effect)?.delivery == .afterCommit) record,
    ];
    if (delivered.isEmpty) return;
    final D made;
    try {
      made = dependencies();
    } on Object catch (error, stackTrace) {
      for (final record in delivered) {
        settled?.call(record, delivered: false);
      }
      thrown(error, stackTrace);
      return;
    }
    for (final record in delivered) {
      final route = registry.routeFor(record.effect)!;
      final ctx = EffectContext(
        effectId: record.effectId,
        type: route.name,
        requestId: origin.id,
        traceId: origin.traceId,
        traceparent: origin.traceparent,
        tracestate: origin.tracestate,
        recordedAt: record.recordedAt,
        deadline: origin.deadline,
        logger: origin.logger,
      );
      Object failure;
      try {
        if (await route.handle(record.effect, ctx, made) case Fail(:final issues)) {
          failure = origin.logger.redaction.codes(issues);
        } else {
          settled?.call(record, delivered: true);
          continue;
        }
      } on Object catch (error) {
        failure = '$error';
      }
      settled?.call(record, delivered: false);
      origin.logger.log(.error, 'An effect handler failed after the commit. The engine dropped the effect.', {
        ...origin._fields,
        'effectId': record.effectId,
        'type': route.name,
        'failure': failure,
      });
    }
  }
}
