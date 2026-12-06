/// The store of the outbox, and the values that it keeps.
library;

import 'package:cadence_contract/cadence_contract.dart';

import '../http/request_id.dart';
import '../job/job_store.dart';
import 'effect_id.dart';

/// One recorded effect, as the outbox keeps it.
///
/// The engine makes an envelope for each outbox effect of a request. The [data] is the Data of the contract of
/// the effect, so a relay in another process can parse it again.
final class EffectEnvelope {
  /// Makes the envelope.
  const EffectEnvelope({
    required this.effectId,
    required this.type,
    required this.data,
    required this.eager,
    required this.requestId,
    required this.endpoint,
    required this.recordedAt,
    this.orderingKey,
    this.traceId,
    this.traceparent,
    this.subject,
    this.version,
  });

  /// The id of the effect, a ULID. Use it as the idempotency key of the delivery.
  final EffectId effectId;

  /// The name of the contract of the effect, for example `ProductCreated`.
  final String type;

  /// The Data of the effect, from its contract.
  final Object? data;

  /// If `true`, the engine also delivers the effect after the response. The relay then waits before it claims it.
  final bool eager;

  /// The id of the request that recorded the effect.
  final RequestId requestId;

  /// The name of the endpoint that recorded the effect, for example `CreateProduct`.
  final String endpoint;

  /// The time when the handler recorded the effect.
  final DateTime recordedAt;

  /// The key of the sequence of the effect, or `null`. The relay delivers the effects with one key in sequence.
  final String? orderingKey;

  /// The id of the trace of the request, or `null`.
  final String? traceId;

  /// The W3C `traceparent` of the server span of the request, or `null`. The span of the delivery links to it.
  final String? traceparent;

  /// The subject of the caller that caused the effect, or `null` for an anonymous caller.
  final String? subject;

  /// The API version of the request, or `null`.
  final String? version;

  @override
  String toString() => 'EffectEnvelope($type, $effectId)';
}

/// An envelope that a relay claimed, with the number of the delivery attempt.
final class OutboxEntry {
  /// Makes the entry.
  const OutboxEntry(this.envelope, {required this.attempt, this.issues});

  /// The recorded effect.
  final EffectEnvelope envelope;

  /// The number of this delivery attempt. The first claim is `1`, and each claim adds one.
  final int attempt;

  /// The issues of the last failed attempt, or `null` if no attempt failed.
  final Issues? issues;

  @override
  String toString() => 'OutboxEntry(${envelope.type}, ${envelope.effectId}, attempt $attempt)';
}

/// The outbox of an app: the effects that the engine must deliver after the commit.
///
/// The app implements this interface for its database, the same as `IdempotencyStore`. The engine calls [append]
/// in the unit of work of the request, so the effects commit or roll back with the data. A relay then calls
/// [claim], delivers each entry, and records the result with [delivered], [retryLater] or [dead].
///
/// The methods do not throw. A failure is a `Fail`.
abstract interface class OutboxStore {
  /// The kind of an effect id that is already there: `Conflict` with the reason `duplicate_effect`. [append] gives it.
  static const duplicateEffect = Conflict(reason: 'duplicate_effect');

  /// The kind of a lost claim: `Conflict` with the reason `claim_lost`. It is the same kind as `JobStore.claimLost`.
  static const claimLost = JobStore.claimLost;

  /// Adds the [envelopes] as pending entries, in the current unit of work.
  ///
  /// If an entry with the same effect id is already there, gives `Fail` with [duplicateEffect].
  Future<Checked<void>> append(List<EffectEnvelope> envelopes);

  /// Claims a maximum of [limit] entries that a relay can deliver now, in the sequence of their record time.
  ///
  /// An entry can be claimed if it is pending and due, or if the lease of its last claim ended. The claim holds each
  /// entry for [lease]. If the relay stops, another relay can claim the entry after the lease. An eager entry that
  /// no attempt claimed yet is not claimed until [eagerGrace] after its record time. Thus the relay does not race
  /// the delivery after the response.
  ///
  /// Keep the sequence of each `orderingKey`. Do not give an entry if an earlier entry with the same key is pending
  /// or claimed. A delivered entry or a dead entry does not stop the next entry.
  ///
  /// If the store fails, gives a `Fail`.
  Future<Checked<List<OutboxEntry>>> claim({required int limit, required Duration lease, required Duration eagerGrace});

  /// Records that the effect [effectId] was delivered. The entry is not claimed again.
  ///
  /// If the store has no entry [effectId], gives `Fail` with `NotFound`.
  ///
  /// If [attempt] is not `null`, the store changes the entry only if it is claimed with that attempt. Else it gives
  /// `Fail` with [claimLost]: the lease ended, and another relay claimed the entry.
  Future<Checked<void>> delivered(EffectId effectId, {int? attempt});

  /// Records that the delivery of [effectId] failed with [issues]. The entry is pending again, and due [at].
  ///
  /// If the store has no entry [effectId], gives `Fail` with `NotFound`.
  ///
  /// If [attempt] is not `null`, the store changes the entry only if it is claimed with that attempt. Else it gives
  /// `Fail` with [claimLost]: the lease ended, and another relay claimed the entry.
  Future<Checked<void>> retryLater(EffectId effectId, {required DateTime at, required Issues issues, int? attempt});

  /// Records that the delivery of [effectId] failed with [issues], and must not be tried again.
  ///
  /// The entry stays in the store with its issues, so an operator can examine it. If the store has no entry
  /// [effectId], gives `Fail` with `NotFound`.
  ///
  /// If [attempt] is not `null`, the store changes the entry only if it is claimed with that attempt. Else it gives
  /// `Fail` with [claimLost]: the lease ended, and another relay claimed the entry.
  Future<Checked<void>> dead(EffectId effectId, {required Issues issues, int? attempt});

  /// Adds each of the [envelopes] with [add], one after the other.
  ///
  /// Use this method in [append] if your store writes one row for each envelope. [add] writes the row of one
  /// envelope. It gives `true` if it added the row, and `false` if a row with the same effect id is already there.
  ///
  /// - If two of the [envelopes] have the same effect id, gives `Fail` with [duplicateEffect] and does not
  ///   call [add].
  /// - If [add] gives `false`, gives the same `Fail`.
  /// - If [add] gives a `Fail`, stops and gives that `Fail`.
  ///
  /// This method does not throw.
  static Future<Checked<void>> appendEach(
    List<EffectEnvelope> envelopes,
    Future<Checked<bool>> Function(EffectEnvelope envelope) add,
  ) async {
    if (hasDuplicateIds(envelopes)) return _duplicate;
    for (final envelope in envelopes) {
      switch (await add(envelope)) {
        case Fail(:final issues):
          return Fail(issues);
        case Pass(value: false):
          return _duplicate;
        case Pass():
      }
    }
    return Checked.ok;
  }

  /// Whether two of the [envelopes] have the same effect id.
  ///
  /// A store that does not use [appendEach] calls this method in [append]. If it gives `true`, give `Fail` with
  /// [duplicateEffect].
  static bool hasDuplicateIds(List<EffectEnvelope> envelopes) =>
      envelopes.map((envelope) => envelope.effectId).toSet().length != envelopes.length;

  static final _duplicate = Fail<void>(Issues.single(duplicateEffect));
}
