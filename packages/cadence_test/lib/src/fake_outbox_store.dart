/// An outbox store in memory, for tests.
library;

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';

/// The state of an entry of a [FakeOutboxStore].
enum FakeOutboxStatus {
  /// The entry waits for a delivery.
  pending,

  /// A relay claimed the entry, and its lease did not end.
  claimed,

  /// The effect was delivered.
  delivered,

  /// The delivery failed, and the store does not give the entry again.
  dead,
}

/// An entry of a [FakeOutboxStore], with its state.
final class FakeOutboxRecord {
  FakeOutboxRecord._(this.envelope, this._dueAt);

  /// The recorded effect.
  final EffectEnvelope envelope;

  /// The state of the entry.
  FakeOutboxStatus get status => _status;
  FakeOutboxStatus _status = .pending;

  /// The number of claims of the entry.
  int get attempts => _attempts;
  var _attempts = 0;

  /// The issues of the last failed attempt, or `null`.
  Issues? get issues => _issues;
  Issues? _issues;

  DateTime _dueAt;
  DateTime? _leaseUntil;

  @override
  String toString() => 'FakeOutboxRecord(${envelope.type}, ${envelope.effectId}, ${_status.name})';
}

/// An [OutboxStore] in memory, with a claim that has a lease.
///
/// The store has no transaction: [append] adds the entries at once. If [append] runs in a work that does not commit,
/// for example after `FakeUnitOfWork.failNextCommit`, the store removes the entries again, as a rollback of a real
/// store does. Give an `MkClock` to `clock`, and move the time in the test.
///
/// The claim keeps the sequence of an `orderingKey`. It does not give an entry if an earlier entry with the same key
/// is pending or claimed. A delivered entry or a dead entry does not stop the next entry.
///
/// The [log] records each call:
///
/// - `append <type> <id>`, one item for each envelope.
/// - `drop <id>`, if the work of the append does not commit.
/// - `claim <count>`.
/// - `delivered <id>`, `retry_later <id>` or `dead <id>`.
///
/// ```dart
/// final outbox = FakeOutboxStore(clock: MkClock(DateTime.utc(2026, 12, 8)));
/// // Send the requests.
/// expect(outbox.pending.map((record) => record.envelope.type), ['ProductCreated']);
/// ```
final class FakeOutboxStore implements OutboxStore {
  /// Makes an empty store. The default [clock] is the clock of the system.
  FakeOutboxStore({Clock clock = const Clock.system()}) : _clock = clock;

  final Clock _clock;
  final Map<String, FakeOutboxRecord> _records = {};
  final List<String> _log = [];
  final List<Issues> _failures = [];

  /// The calls, in sequence.
  List<String> get log => .unmodifiable(_log);

  /// Each entry, in the sequence of [append].
  List<FakeOutboxRecord> get records => .unmodifiable(_records.values);

  /// The entries that wait for a delivery, also the claimed entries.
  List<FakeOutboxRecord> get pending => [
    for (final record in _records.values)
      if (record.status == .pending || record.status == .claimed) record,
  ];

  /// The entries with the [status], in the sequence of [append].
  List<FakeOutboxRecord> withStatus(FakeOutboxStatus status) => [
    for (final record in _records.values)
      if (record.status == status) record,
  ];

  /// Makes the next call fail with the [issues]. The call does not change the store.
  ///
  /// Each call to this method adds one failure. The calls use the failures in sequence.
  void failNext(Issues issues) => _failures.add(issues);

  @override
  Future<Checked<void>> append(List<EffectEnvelope> envelopes) async {
    if (_failure() case final failure?) return failure;
    final ids = <String>{};
    for (final envelope in envelopes) {
      if (_records.containsKey(envelope.effectId) || !ids.add(envelope.effectId)) {
        return Fail(Issues.single(OutboxStore.duplicateEffect));
      }
    }
    for (final envelope in envelopes) {
      _records[envelope.effectId] = FakeOutboxRecord._(envelope, envelope.recordedAt);
      _log.add('append ${envelope.type} ${envelope.effectId}');
    }
    Work.onRollback(() async => _drop(envelopes));
    return Checked.ok;
  }

  /// Removes the entries of the [envelopes], because their work did not commit.
  Checked<void> _drop(List<EffectEnvelope> envelopes) {
    for (final envelope in envelopes) {
      if (_records.remove(envelope.effectId) != null) _log.add('drop ${envelope.effectId}');
    }
    return Checked.ok;
  }

  @override
  Future<Checked<List<OutboxEntry>>> claim({
    required int limit,
    required Duration lease,
    required Duration eagerGrace,
  }) async {
    if (_failure() case final failure?) return failure;
    final now = _clock.now();
    final claimed = [for (final record in _free(now, eagerGrace).take(limit)) _claim(record, now, lease)];
    _log.add('claim ${claimed.length}');
    return Pass(claimed);
  }

  /// Gives each open record that a claim at [now] can take, in the sequence of the outbox.
  ///
  /// The [eagerGrace] applies to records that the eager relay can deliver.
  List<FakeOutboxRecord> _free(DateTime now, Duration eagerGrace) {
    final sorted = _records.values.toList()..sort(_bySequence);
    // A key is blocked when its first open entry is not free now.
    final blocked = <String>{};
    final free = <FakeOutboxRecord>[];
    for (final record in sorted) {
      if (record.status == .delivered || record.status == .dead) continue;
      final key = record.envelope.orderingKey;
      if (key != null && !blocked.add(key)) continue;
      if (_claimable(record, now, eagerGrace)) free.add(record);
    }
    return free;
  }

  /// Claims the [record] at [now] for the [lease], and gives its entry with the attempt.
  static OutboxEntry _claim(FakeOutboxRecord record, DateTime now, Duration lease) {
    record
      .._status = .claimed
      .._leaseUntil = now.add(lease)
      .._attempts += 1;
    return OutboxEntry(record.envelope, attempt: record._attempts, issues: record._issues);
  }

  @override
  Future<Checked<void>> delivered(EffectId effectId, {int? attempt}) =>
      _finish(effectId, attempt: attempt, name: 'delivered', (record) {
        record._status = .delivered;
      });

  @override
  Future<Checked<void>> retryLater(EffectId effectId, {required DateTime at, required Issues issues, int? attempt}) =>
      _finish(effectId, attempt: attempt, name: 'retry_later', (record) {
        record
          .._status = .pending
          .._dueAt = at
          .._issues = issues;
      });

  @override
  Future<Checked<void>> dead(EffectId effectId, {required Issues issues, int? attempt}) =>
      _finish(effectId, attempt: attempt, name: 'dead', (record) {
        record
          .._status = .dead
          .._issues = issues;
      });

  static int _bySequence(FakeOutboxRecord a, FakeOutboxRecord b) {
    final order = a.envelope.recordedAt.compareTo(b.envelope.recordedAt);
    return order != 0 ? order : a.envelope.effectId.compareTo(b.envelope.effectId);
  }

  /// Whether a relay can claim the [record] at [now].
  static bool _claimable(FakeOutboxRecord record, DateTime now, Duration eagerGrace) => switch (record.status) {
    .pending =>
      !record._dueAt.isAfter(now) &&
          !(record.envelope.eager && record.attempts == 0 && record.envelope.recordedAt.add(eagerGrace).isAfter(now)),
    .claimed => !record._leaseUntil!.isAfter(now),
    .delivered || .dead => false,
  };

  Future<Checked<void>> _finish(
    String effectId,
    void Function(FakeOutboxRecord record) change, {
    required int? attempt,
    required String name,
  }) async {
    if (_failure() case final failure?) return failure;
    final record = _records[effectId];
    if (record == null) return Fail(Issues.single(NotFound('outbox entry', id: effectId)));
    if (attempt != null && (record.status != .claimed || record.attempts != attempt)) {
      return Fail(Issues.single(OutboxStore.claimLost));
    }
    change(record);
    _log.add('$name $effectId');
    return Checked.ok;
  }

  Fail<Never>? _failure() => _failures.isEmpty ? null : .new(_failures.removeAt(0));

  @override
  String toString() => 'FakeOutboxStore(${_records.length} entries)';
}
