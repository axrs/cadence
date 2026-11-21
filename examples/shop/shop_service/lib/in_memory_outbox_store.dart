/// The outbox of the shop, in memory.
///
/// The engine adds the events of `shopEffects` to the outbox in the transaction of the request. The relay of
/// `bin/server.dart` claims each entry that the engine did not deliver after the response.
library;

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';

import 'memory_guard.dart';

/// One entry of a [InMemoryOutboxStore], as a test or an operator sees it.
typedef MemoryOutboxEntry = ({String effectId, String type, String status, int attempts, Issues? issues});

/// An [OutboxStore] on the table `outbox` of a `MemoryDatabase`.
///
/// The store works as a store on a SQL database. Each row is one effect, by its effect id, with these states:
///
/// - `pending`: the entry waits for a delivery.
/// - `claimed`: a relay holds the entry until the end of its lease.
/// - `delivered` or `dead`: no relay claims the entry again.
///
/// The engine calls [append] in the transaction of the request, so the entry commits or rolls back with the
/// product. The relay calls the other methods, each in a transaction of its own. Each write puts a new map in the
/// row, so the commit finds the change.
final class InMemoryOutboxStore implements OutboxStore {
  /// Makes the store on the [rows] of a table. The store writes to [rows].
  ///
  /// The store uses [now] for the leases and the due times. If you give [work], the store calls `work.check()`
  /// before each call. If you give [guard], the store also calls it before each call.
  InMemoryOutboxStore.on(
    Map<String, Map<String, Object?>> rows, {
    DateTime Function()? now,
    Work<Object?>? work,
    MemoryGuard? guard,
  }) : _rows = rows,
       _now = now ?? DateTime.now,
       _work = work,
       _guard = guard;

  /// The rows of the table, by id. They are the rows of a transaction, or the committed rows.
  final Map<String, Map<String, Object?>> _rows;

  /// The clock of the times of a change.
  final DateTime Function() _now;

  /// The work of the request. If it is not `null`, the store calls `work.check()` before each call.
  final Work<Object?>? _work;

  /// The guard of the transaction: the time limit, the read-only state and the isolation.
  final MemoryGuard? _guard;

  /// Each entry, in the sequence of the record times.
  List<MemoryOutboxEntry> get entries => [
    for (final MapEntry(key: id, value: row) in _sorted())
      (
        effectId: id,
        type: row['type']! as String,
        status: row['status']! as String,
        attempts: row['attempts']! as int,
        issues: row['issues'] as Issues?,
      ),
  ];

  @override
  Future<Checked<void>> append(List<EffectEnvelope> envelopes) async {
    if (_refused() case final refused?) return refused;
    final ids = <String>{};
    for (final envelope in envelopes) {
      if (_rows.containsKey(envelope.effectId) || !ids.add(envelope.effectId)) {
        return Fail(Issues.single(const Conflict(reason: 'duplicate_effect')));
      }
    }
    for (final e in envelopes) {
      _rows[e.effectId] = {
        'type': e.type,
        'data': e.data,
        'eager': e.eager,
        'orderingKey': e.orderingKey,
        'requestId': e.requestId,
        'traceId': e.traceId,
        'subject': e.subject,
        'endpoint': e.endpoint,
        'version': e.version,
        'recordedAt': e.recordedAt,
        'status': 'pending',
        'attempts': 0,
        'dueAt': e.recordedAt,
      };
    }
    return Checked.ok;
  }

  /// Claims the entries that are due, in the sequence of their record times.
  ///
  /// The claim does not give an entry if an earlier entry with the same `orderingKey` is pending or claimed. It does
  /// not give an eager entry before [eagerGrace] after its record time, if no relay claimed it yet.
  @override
  Future<Checked<List<OutboxEntry>>> claim({
    required int limit,
    required Duration lease,
    required Duration eagerGrace,
  }) async {
    if (_refused() case final refused?) return refused;
    final now = _now();
    final blocked = <String>{};
    final claimed = <OutboxEntry>[];
    for (final MapEntry(key: id, value: row) in _sorted()) {
      if (claimed.length == limit) break;
      final status = row['status'];
      if (status == 'delivered' || status == 'dead') continue;
      if (row['orderingKey'] case final String key when !blocked.add(key)) continue;
      if (!_claimable(row, now, eagerGrace)) continue;
      final attempt = (row['attempts']! as int) + 1;
      _rows[id] = {...row, 'status': 'claimed', 'attempts': attempt, 'leaseUntil': now.add(lease)};
      claimed.add(OutboxEntry(_envelopeOf(id, row), attempt: attempt, issues: row['issues'] as Issues?));
    }
    return Pass(claimed);
  }

  @override
  Future<Checked<void>> delivered(String effectId, {int? attempt}) =>
      _change(effectId, attempt, {'status': 'delivered'});

  @override
  Future<Checked<void>> retryLater(String effectId, {required DateTime at, required Issues issues, int? attempt}) =>
      _change(effectId, attempt, {'status': 'pending', 'dueAt': at, 'issues': issues});

  @override
  Future<Checked<void>> dead(String effectId, {required Issues issues, int? attempt}) =>
      _change(effectId, attempt, {'status': 'dead', 'issues': issues});

  /// Puts the [values] in the row of [effectId]. If the row is not there, gives `Fail` with `NotFound`.
  ///
  /// If [attempt] is not `null` and the row is not claimed with that attempt, gives `Conflict`: another relay holds
  /// the entry.
  Future<Checked<void>> _change(String effectId, int? attempt, Map<String, Object?> values) async {
    if (_refused() case final refused?) return refused;
    final row = _rows[effectId];
    if (row == null) return Fail(Issues.single(NotFound('outbox entry', effectId)));
    if (attempt != null && (row['status'] != 'claimed' || row['attempts'] != attempt)) {
      return Fail(Issues.single(const Conflict(reason: 'claim_lost')));
    }
    _rows[effectId] = {...row, ...values};
    return Checked.ok;
  }

  /// Gives the `Fail` of the checks of the work and the guard, or `null` if the store can continue.
  Fail<Never>? _refused() {
    for (final check in [_work?.check(), _guard?.call(write: true)]) {
      if (check case Fail(:final issues)) return Fail(issues);
    }
    return null;
  }

  /// The rows in the sequence of their record times, and then of their ids.
  List<MapEntry<String, Map<String, Object?>>> _sorted() => _rows.entries.toList()
    ..sort((a, b) {
      final order = (a.value['recordedAt']! as DateTime).compareTo(b.value['recordedAt']! as DateTime);
      return order != 0 ? order : a.key.compareTo(b.key);
    });

  /// Whether a relay can claim the [row] at [now].
  static bool _claimable(Map<String, Object?> row, DateTime now, Duration eagerGrace) => switch (row['status']) {
    'pending' =>
      !(row['dueAt']! as DateTime).isAfter(now) &&
          !(row['eager'] == true &&
              row['attempts'] == 0 &&
              (row['recordedAt']! as DateTime).add(eagerGrace).isAfter(now)),
    'claimed' => !(row['leaseUntil']! as DateTime).isAfter(now),
    _ => false,
  };

  /// Gives the envelope of the effect [id] from its [row].
  static EffectEnvelope _envelopeOf(String id, Map<String, Object?> row) => EffectEnvelope(
    effectId: id,
    type: row['type']! as String,
    data: row['data'],
    eager: row['eager']! as bool,
    orderingKey: row['orderingKey'] as String?,
    requestId: row['requestId']! as String,
    traceId: row['traceId'] as String?,
    subject: row['subject'] as String?,
    endpoint: row['endpoint']! as String,
    version: row['version'] as String?,
    recordedAt: row['recordedAt']! as DateTime,
  );
}
