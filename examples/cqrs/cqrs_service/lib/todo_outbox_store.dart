/// The outbox of the to-do service, in memory.
///
/// The engine adds each event of a command to the outbox, in the transaction of the command. After the response,
/// the engine delivers the event. If that delivery fails, the relay of `bin/server.dart` claims the entry and
/// tries again. Thus the projector gets each event at least one time.
library;

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';

import 'todo_database.dart';

/// The states of an entry of the outbox.
enum OutboxStatus {
  /// The entry waits for a delivery.
  pending,

  /// A relay holds the entry until the end of its lease.
  claimed,

  /// The effect was delivered. No relay claims the entry again.
  delivered,

  /// The delivery failed, and no relay tries it again.
  dead,
}

/// One row of the table `outbox`. A row does not change: a write puts a new row.
final class OutboxRow {
  /// Makes the row.
  const OutboxRow(
    this.envelope, {
    required this.status,
    required this.dueAt,
    this.attempts = 0,
    this.lease,
    this.issues,
  });

  /// The recorded effect.
  final EffectEnvelope envelope;

  /// The state of the entry.
  final OutboxStatus status;

  /// The number of claims.
  final int attempts;

  /// The time after which a relay can claim the pending entry.
  final DateTime dueAt;

  /// The end of the lease of a claimed entry, or `null`.
  final DateTime? lease;

  /// The issues of the last failed delivery, or `null`.
  final Issues? issues;

  /// Gives a copy of the row with the [status] and the other values that are not `null`.
  OutboxRow _with({required OutboxStatus status, int? attempts, DateTime? dueAt, DateTime? lease, Issues? issues}) =>
      OutboxRow(
        envelope,
        status: status,
        attempts: attempts ?? this.attempts,
        dueAt: dueAt ?? this.dueAt,
        lease: lease,
        issues: issues ?? this.issues,
      );
}

/// An [OutboxStore] on the table `outbox` of a [TodoTables].
///
/// The engine calls [append] in the transaction of the request, so the event commits or rolls back with the
/// change of the write model. The relay calls the other methods, each in a transaction of its own.
final class TodoOutboxStore implements OutboxStore {
  /// Makes the store on the tables of a transaction or a database. The store uses [now] for the leases and the due
  /// times.
  TodoOutboxStore(this._tables, {required DateTime Function() now}) : _now = now;

  /// The name of the table.
  static const table = 'outbox';

  /// The rows of the transaction or of the database.
  final TodoTables _tables;

  /// The clock of the leases and the due times.
  final DateTime Function() _now;

  /// Each row, in the sequence of the record times.
  List<OutboxRow> get rows => _tables.all<OutboxRow>(table).toList()
    ..sort((a, b) {
      final order = a.envelope.recordedAt.compareTo(b.envelope.recordedAt);
      return order != 0 ? order : a.envelope.effectId.compareTo(b.envelope.effectId);
    });

  @override
  Future<Checked<void>> append(List<EffectEnvelope> envelopes) async {
    final ids = {for (final envelope in envelopes) envelope.effectId};
    if (ids.length != envelopes.length || ids.any((id) => _tables.read<OutboxRow>(table, id) != null)) {
      return Fail(Issues.single(const Conflict(reason: 'duplicate_effect')));
    }
    for (final envelope in envelopes) {
      _tables.write(
        table,
        envelope.effectId,
        OutboxRow(envelope, status: .pending, dueAt: envelope.recordedAt),
      );
    }
    return Checked.ok;
  }

  @override
  Future<Checked<List<OutboxEntry>>> claim({
    required int limit,
    required Duration lease,
    required Duration eagerGrace,
  }) async {
    final now = _now();
    final blocked = <String>{};
    final claimed = <OutboxEntry>[];
    for (final row in rows) {
      if (claimed.length == limit) break;
      if (row.status == .delivered || row.status == .dead) continue;
      // Keep the sequence of each key: the first open entry of a key stops the next entries of that key.
      if (row.envelope.orderingKey case final key? when !blocked.add(key)) continue;
      if (!_claimable(row, now, eagerGrace)) continue;
      final next = row._with(status: .claimed, attempts: row.attempts + 1, lease: now.add(lease));
      _tables.write(table, row.envelope.effectId, next);
      claimed.add(OutboxEntry(row.envelope, attempt: next.attempts, issues: row.issues));
    }
    return Pass(claimed);
  }

  @override
  Future<Checked<void>> delivered(String effectId, {int? attempt}) async =>
      _change(effectId, attempt, (row) => row._with(status: .delivered));

  @override
  Future<Checked<void>> retryLater(
    String effectId, {
    required DateTime at,
    required Issues issues,
    int? attempt,
  }) async => _change(effectId, attempt, (row) => row._with(status: .pending, dueAt: at, issues: issues));

  @override
  Future<Checked<void>> dead(String effectId, {required Issues issues, int? attempt}) async =>
      _change(effectId, attempt, (row) => row._with(status: .dead, issues: issues));

  /// Puts the result of [change] in place of the row [effectId]. If there is no row, gives `NotFound`.
  ///
  /// If [attempt] is not `null` and the row is not claimed with that attempt, gives `Conflict`: another relay holds
  /// the entry.
  Checked<void> _change(String effectId, int? attempt, OutboxRow Function(OutboxRow row) change) {
    final row = _tables.read<OutboxRow>(table, effectId);
    if (row == null) return Fail(Issues.single(NotFound('outbox entry', id: effectId)));
    if (attempt != null && (row.status != .claimed || row.attempts != attempt)) {
      return Fail(Issues.single(const Conflict(reason: 'claim_lost')));
    }
    _tables.write(table, effectId, change(row));
    return .ok;
  }

  /// Whether a relay can claim the [row] at [now]. An eager entry waits for [eagerGrace] before its first claim.
  static bool _claimable(OutboxRow row, DateTime now, Duration eagerGrace) => switch (row.status) {
    .pending =>
      !row.dueAt.isAfter(now) &&
          !(row.envelope.eager && row.attempts == 0 && row.envelope.recordedAt.add(eagerGrace).isAfter(now)),
    .claimed => !row.lease!.isAfter(now),
    .delivered || .dead => false,
  };
}
