/// The outbox in a SQLite table.
library;

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';

import 'json_data.dart';
import 'sqlite_tx.dart';
import 'stored_issue.dart';

/// An [OutboxStore] on the table `cadence_outbox`, in the transaction of a work.
///
/// - [append] adds the entries in the transaction of the request. They commit or roll back with the data.
/// - [claim] marks the entries that it gives as claimed, with a lease. The writes of SQLite go one after the other,
///   so two relays do not claim the same entry. Commit the work of the claim, so that the lease is visible. If a
///   relay stops, an other relay claims the entry when the lease ends.
/// - [delivered], [retryLater] and [dead] record the result of a delivery.
///
/// The store writes, so use it only in a work that writes.
///
/// Make the table with the file `lib/sql/sqlite/cadence_outbox.sql` of this package. Copy the file into the
/// migrations of your service, and apply it with your migration tool, for example Flyway.
final class SqliteOutboxStore implements OutboxStore {
  /// Makes the store on the transaction [tx] of a work.
  ///
  /// If you give [work], the store calls `work.check()` before each call. The [clock] gives the time of a claim.
  const SqliteOutboxStore(this.tx, {Work<Object?>? work, Clock clock = const Clock.system()})
    : _work = work,
      _clock = clock;

  /// The transaction of the work.
  final SqliteTx tx;

  final Work<Object?>? _work;
  final Clock _clock;

  static const _columns =
      'effect_id, type, data, eager, request_id, endpoint, recorded_at, ordering_key, trace_id, traceparent, '
      'subject, version';

  static const _append =
      '''
INSERT INTO cadence_outbox ($_columns, due_at)
VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8, ?9, ?10, ?11, ?12, ?7)
ON CONFLICT (effect_id) DO NOTHING
RETURNING 1 AS added''';

  // ?1 now, ?2 start of the eager grace, ?3 limit, ?4 end of the lease.
  // An entry is free if it is pending and due, out of the grace of an eager entry, or claimed with an ended lease.
  // An entry with an ordering key is free only if no earlier entry with the same key is open.
  static const _claim = '''
UPDATE cadence_outbox SET status = 'claimed', lease_until = ?4, attempts = attempts + 1
WHERE effect_id IN (
  SELECT o.effect_id FROM cadence_outbox o
  WHERE o.status IN ('pending', 'claimed')
    AND CASE WHEN o.status = 'pending'
      THEN o.due_at <= ?1 AND NOT (o.eager = 1 AND o.attempts = 0 AND o.recorded_at > ?2)
      ELSE o.lease_until <= ?1 END
    AND (o.ordering_key IS NULL OR NOT EXISTS (
      SELECT 1 FROM cadence_outbox e
      WHERE e.ordering_key = o.ordering_key AND e.status IN ('pending', 'claimed')
        AND (e.recorded_at, e.effect_id) < (o.recorded_at, o.effect_id)))
  ORDER BY o.recorded_at, o.effect_id
  LIMIT ?3
)
RETURNING $_columns, attempts, issues''';

  static const _delivered =
      "UPDATE cadence_outbox SET status = 'delivered', lease_until = NULL "
      "WHERE effect_id = ?1 AND (?2 IS NULL OR (status = 'claimed' AND attempts = ?2)) RETURNING 1 AS done";

  static const _retryLater = '''
UPDATE cadence_outbox SET status = 'pending', due_at = ?2, lease_until = NULL, issues = ?3
WHERE effect_id = ?1 AND (?4 IS NULL OR (status = 'claimed' AND attempts = ?4)) RETURNING 1 AS done''';

  static const _dead = '''
UPDATE cadence_outbox SET status = 'dead', lease_until = NULL, issues = ?2
WHERE effect_id = ?1 AND (?3 IS NULL OR (status = 'claimed' AND attempts = ?3)) RETURNING 1 AS done''';

  /// Adds the [envelopes] as pending entries in the transaction.
  ///
  /// If an entry with the same effect id is there, gives `Fail` with `Conflict(reason: 'duplicate_effect')`. Then
  /// roll back the work. If the Data of an effect is not Data, gives the `Fail` of the JSON codec.
  @override
  Future<Checked<void>> append(List<EffectEnvelope> envelopes) async {
    if (_work?.check() case Fail(:final issues)) return Fail(issues);
    if (envelopes.map((envelope) => envelope.effectId).toSet().length != envelopes.length) return _duplicate;
    for (final envelope in envelopes) {
      final String data;
      switch (jsonText(envelope.data)) {
        case Fail(:final issues):
          return Fail(issues);
        case Pass(:final value):
          data = value;
      }
      final added = await tx.execute(_append, [
        envelope.effectId,
        envelope.type,
        data,
        if (envelope.eager) 1 else 0,
        envelope.requestId,
        envelope.endpoint,
        _us(envelope.recordedAt),
        envelope.orderingKey,
        envelope.traceId,
        envelope.traceparent,
        envelope.subject,
        envelope.version,
      ]);
      switch (added) {
        case Fail(:final issues):
          return Fail(issues);
        case Pass(:final value) when value.rows.isEmpty:
          return _duplicate;
        case Pass():
      }
    }
    return Checked.ok;
  }

  /// Claims a maximum of [limit] free entries, in the sequence of their record time.
  ///
  /// The Data of an entry is the JSON value of the row. The issues of the last failed attempt have the kind
  /// `StoredIssue`.
  @override
  Future<Checked<List<OutboxEntry>>> claim({
    required int limit,
    required Duration lease,
    required Duration eagerGrace,
  }) async {
    if (_work?.check() case Fail(:final issues)) return Fail(issues);
    final now = _clock.now().toUtc();
    final claimed = await tx.execute(_claim, [_us(now), _us(now.subtract(eagerGrace)), limit, _us(now.add(lease))]);
    return claimed.map((result) {
      final entries = [for (final row in result.rows) _entryOf(row)];
      // `RETURNING` does not keep the sequence of the claim.
      return entries..sort(_bySequence);
    });
  }

  /// Records that the effect [effectId] was delivered. If there is no entry [effectId], gives `Fail` with `NotFound`.
  @override
  Future<Checked<void>> delivered(String effectId, {int? attempt}) =>
      _finish(_delivered, effectId, [attempt], attempt: attempt);

  /// Makes the entry [effectId] pending again, and due [at]. If there is no entry [effectId], gives `Fail` with
  /// `NotFound`.
  @override
  Future<Checked<void>> retryLater(String effectId, {required DateTime at, required Issues issues, int? attempt}) =>
      _finish(_retryLater, effectId, [_us(at), _issuesText(issues), attempt], attempt: attempt);

  /// Records that the entry [effectId] is dead, with its [issues]. If there is no entry [effectId], gives `Fail` with
  /// `NotFound`.
  @override
  Future<Checked<void>> dead(String effectId, {required Issues issues, int? attempt}) =>
      _finish(_dead, effectId, [_issuesText(issues), attempt], attempt: attempt);

  /// Runs the [statement] that changes the entry [effectId]. If it changes no row, gives `Fail`: with `Conflict` if
  /// the change had an [attempt], else with `NotFound`.
  Future<Checked<void>> _finish(String statement, String effectId, List<Object?> parameters, {int? attempt}) async {
    if (_work?.check() case Fail(:final issues)) return Fail(issues);
    final finished = await tx.execute(statement, [effectId, ...parameters]);
    return finished.andThen(
      (result) => result.rows.isNotEmpty
          ? Checked.ok
          : Fail(
              Issues.single(
                attempt == null ? NotFound('outbox entry', effectId) : const Conflict(reason: 'claim_lost'),
              ),
            ),
    );
  }

  static String? _issuesText(Issues issues) => jsonText(StoredIssue.toJson(issues)).valueOrNull;

  static final _duplicate = Fail<void>(Issues.single(const Conflict(reason: 'duplicate_effect')));

  static int _us(DateTime time) => time.toUtc().microsecondsSinceEpoch;

  static DateTime _time(Object? us) => .fromMicrosecondsSinceEpoch(us is int ? us : 0, isUtc: true);

  static OutboxEntry _entryOf(Map<String, Object?> row) => .new(
    EffectEnvelope(
      effectId: row['effect_id'] as String? ?? '',
      type: row['type'] as String? ?? '',
      data: fromJsonText(row['data']),
      eager: row['eager'] == 1,
      requestId: row['request_id'] as String? ?? '',
      endpoint: row['endpoint'] as String? ?? '',
      recordedAt: _time(row['recorded_at']),
      orderingKey: row['ordering_key'] as String?,
      traceId: row['trace_id'] as String?,
      traceparent: row['traceparent'] as String?,
      subject: row['subject'] as String?,
      version: row['version'] as String?,
    ),
    attempt: row['attempts'] as int? ?? 0,
    issues: StoredIssue.fromJson(fromJsonText(row['issues'])),
  );

  static int _bySequence(OutboxEntry a, OutboxEntry b) {
    final order = a.envelope.recordedAt.compareTo(b.envelope.recordedAt);
    return order != 0 ? order : a.envelope.effectId.compareTo(b.envelope.effectId);
  }

  @override
  String toString() => 'SqliteOutboxStore($tx)';
}
