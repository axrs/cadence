/// The outbox in a Postgres table.
library;

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart' hide Endpoint;
import 'package:postgres/postgres.dart';

import 'json_data.dart';
import 'pg_pool.dart';
import 'stored_issue.dart';

/// An [OutboxStore] on the table `cadence_outbox`, in the transaction of a work.
///
/// - [append] adds the entries in the transaction of the request. They commit or roll back with the data.
/// - [claim] locks the entries that it gives with `FOR UPDATE SKIP LOCKED`. Thus two relays do not claim the same
///   entry. Each claim has a lease. If a relay stops, an other relay claims the entry when the lease ends.
/// - [delivered], [retryLater] and [dead] record the result of a delivery.
///
/// Make the table before the first request.
///
/// Make the table with the file `lib/sql/postgres/cadence_outbox.sql` of this package. Copy the file into the migrations of
/// your service, and apply it with your migration tool, for example Flyway.
final class PgOutboxStore implements OutboxStore {
  /// Makes the store on the transaction [tx] of a work.
  ///
  /// If you give [work], the store calls `work.check()` before each call. The [clock] gives the time of a claim.
  PgOutboxStore(this.tx, {Work<Object?>? work, Clock clock = const Clock.system()}) : _work = work, _clock = clock;

  /// The transaction of the work.
  final PgTx tx;

  final Work<Object?>? _work;
  final Clock _clock;

  /// The statements that make the table and its indexes, if they are not there.
  ///
  /// Use the file `lib/sql/postgres/cadence_outbox.sql` in a migration. These statements go in a later version.
  ///
  /// The `status` of an entry is `pending`, `claimed`, `delivered` or `dead`.
  static const schema = [
    '''
CREATE TABLE IF NOT EXISTS cadence_outbox (
  effect_id text PRIMARY KEY,
  type text NOT NULL,
  data jsonb,
  eager boolean NOT NULL,
  request_id text NOT NULL,
  endpoint text NOT NULL,
  recorded_at timestamptz NOT NULL,
  ordering_key text,
  trace_id text,
  traceparent text,
  subject text,
  version text,
  status text NOT NULL DEFAULT 'pending',
  attempts integer NOT NULL DEFAULT 0,
  due_at timestamptz NOT NULL,
  lease_until timestamptz,
  issues jsonb
)''',
    // A table of an earlier version has no `traceparent` column.
    'ALTER TABLE cadence_outbox ADD COLUMN IF NOT EXISTS traceparent text',
    'CREATE INDEX IF NOT EXISTS cadence_outbox_open ON cadence_outbox (recorded_at, effect_id) '
        "WHERE status IN ('pending', 'claimed')",
    'CREATE INDEX IF NOT EXISTS cadence_outbox_ordering_key ON cadence_outbox (ordering_key, recorded_at, effect_id) '
        "WHERE status IN ('pending', 'claimed') AND ordering_key IS NOT NULL",
  ];

  static final _append = Sql.named('''
INSERT INTO cadence_outbox (effect_id, type, data, eager, request_id, endpoint, recorded_at, ordering_key,
  trace_id, traceparent, subject, version, due_at)
VALUES (@effectId, @type, @data:jsonb, @eager, @requestId, @endpoint, @recordedAt, @orderingKey,
  @traceId, @traceparent, @subject, @version, @recordedAt)
ON CONFLICT (effect_id) DO NOTHING
RETURNING 1''');

  // An entry is free if it is pending and due, out of the grace of an eager entry, or claimed with an ended lease.
  // An entry with an ordering key is free only if no earlier entry with the same key is open.
  static final _claim = Sql.named('''
WITH free AS (
  SELECT o.effect_id FROM cadence_outbox o
  WHERE o.status IN ('pending', 'claimed')
    AND CASE WHEN o.status = 'pending'
      THEN o.due_at <= @now AND NOT (o.eager AND o.attempts = 0 AND o.recorded_at > @graceStart)
      ELSE o.lease_until <= @now END
    AND (o.ordering_key IS NULL OR NOT EXISTS (
      SELECT 1 FROM cadence_outbox e
      WHERE e.ordering_key = o.ordering_key AND e.status IN ('pending', 'claimed')
        AND (e.recorded_at, e.effect_id) < (o.recorded_at, o.effect_id)))
  ORDER BY o.recorded_at, o.effect_id
  LIMIT @limit
  FOR UPDATE SKIP LOCKED
)
UPDATE cadence_outbox c SET status = 'claimed', lease_until = @leaseUntil, attempts = c.attempts + 1
FROM free WHERE c.effect_id = free.effect_id
RETURNING c.effect_id, c.type, c.data, c.eager, c.request_id, c.endpoint, c.recorded_at, c.ordering_key,
  c.trace_id, c.traceparent, c.subject, c.version, c.attempts, c.issues''');

  static final _delivered = Sql.named(
    "UPDATE cadence_outbox SET status = 'delivered', lease_until = NULL WHERE effect_id = @effectId RETURNING 1",
  );

  static final _retryLater = Sql.named('''
UPDATE cadence_outbox SET status = 'pending', due_at = @at, lease_until = NULL, issues = @issues:jsonb
WHERE effect_id = @effectId RETURNING 1''');

  static final _dead = Sql.named('''
UPDATE cadence_outbox SET status = 'dead', lease_until = NULL, issues = @issues:jsonb
WHERE effect_id = @effectId RETURNING 1''');

  /// Adds the [envelopes] as pending entries in the transaction.
  ///
  /// If an entry with the same effect id is there, gives `Fail` with `Conflict(reason: 'duplicate_effect')`. Then
  /// roll back the work. If the Data of an effect is not Data, gives the `Fail` of the JSON codec.
  @override
  Future<Checked<void>> append(List<EffectEnvelope> envelopes) async {
    if (_work?.check() case Fail(:final issues)) return Fail(issues);
    if (envelopes.map((envelope) => envelope.effectId).toSet().length != envelopes.length) return _duplicate;
    for (final envelope in envelopes) {
      final Object? data;
      switch (jsonData(envelope.data)) {
        case Fail(:final issues):
          return Fail(issues);
        case Pass(:final value):
          data = value;
      }
      final added = await tx.execute(
        _append,
        parameters: {
          'effectId': envelope.effectId,
          'type': envelope.type,
          'data': data,
          'eager': envelope.eager,
          'requestId': envelope.requestId,
          'endpoint': envelope.endpoint,
          'recordedAt': envelope.recordedAt.toUtc(),
          'orderingKey': envelope.orderingKey,
          'traceId': envelope.traceId,
          'traceparent': envelope.traceparent,
          'subject': envelope.subject,
          'version': envelope.version,
        },
      );
      switch (added) {
        case Fail(:final issues):
          return Fail(issues);
        case Pass(value: final rows) when rows.isEmpty:
          return _duplicate;
        case Pass():
      }
    }
    return Checked.ok;
  }

  /// Claims a maximum of [limit] free entries, in the sequence of their record time.
  ///
  /// The entries that an other open transaction locked are not in the result. The Data of an entry is the JSON value
  /// of the row. The issues of the last failed attempt have the kind `StoredIssue`.
  @override
  Future<Checked<List<OutboxEntry>>> claim({
    required int limit,
    required Duration lease,
    required Duration eagerGrace,
  }) async {
    if (_work?.check() case Fail(:final issues)) return Fail(issues);
    final now = _clock.now().toUtc();
    final claimed = await tx.execute(
      _claim,
      parameters: {'now': now, 'graceStart': now.subtract(eagerGrace), 'limit': limit, 'leaseUntil': now.add(lease)},
    );
    return claimed.map((rows) {
      final entries = [for (final row in rows) _entryOf(row)];
      // `RETURNING` does not keep the sequence of the claim.
      return entries..sort(_bySequence);
    });
  }

  /// Records that the effect [effectId] was delivered. If there is no entry [effectId], gives `Fail` with `NotFound`.
  @override
  Future<Checked<void>> delivered(String effectId) => _finish(_delivered, effectId, const {});

  /// Makes the entry [effectId] pending again, and due [at]. If there is no entry [effectId], gives `Fail` with
  /// `NotFound`.
  @override
  Future<Checked<void>> retryLater(String effectId, {required DateTime at, required Issues issues}) =>
      _finish(_retryLater, effectId, {'at': at.toUtc(), 'issues': StoredIssue.toJson(issues)});

  /// Records that the entry [effectId] is dead, with its [issues]. If there is no entry [effectId], gives `Fail` with
  /// `NotFound`.
  @override
  Future<Checked<void>> dead(String effectId, {required Issues issues}) =>
      _finish(_dead, effectId, {'issues': StoredIssue.toJson(issues)});

  Future<Checked<void>> _finish(Sql statement, String effectId, Map<String, Object?> parameters) async {
    if (_work?.check() case Fail(:final issues)) return Fail(issues);
    final finished = await tx.execute(statement, parameters: {'effectId': effectId, ...parameters});
    return finished.andThen(
      (rows) => rows.isEmpty ? Fail(Issues.single(NotFound('outbox entry', effectId))) : Checked.ok,
    );
  }

  static final _duplicate = Fail<void>(Issues.single(const Conflict(reason: 'duplicate_effect')));

  static OutboxEntry _entryOf(ResultRow row) {
    final [
      effectId,
      type,
      data,
      eager,
      requestId,
      endpoint,
      recordedAt,
      orderingKey,
      traceId,
      traceparent,
      subject,
      version,
      attempts,
      issues,
    ] = row;
    return OutboxEntry(
      EffectEnvelope(
        effectId: effectId! as String,
        type: type! as String,
        data: data,
        eager: eager! as bool,
        requestId: requestId! as String,
        endpoint: endpoint! as String,
        recordedAt: (recordedAt! as DateTime).toUtc(),
        orderingKey: orderingKey as String?,
        traceId: traceId as String?,
        traceparent: traceparent as String?,
        subject: subject as String?,
        version: version as String?,
      ),
      attempt: attempts! as int,
      issues: StoredIssue.fromJson(issues),
    );
  }

  static int _bySequence(OutboxEntry a, OutboxEntry b) {
    final order = a.envelope.recordedAt.compareTo(b.envelope.recordedAt);
    return order != 0 ? order : a.envelope.effectId.compareTo(b.envelope.effectId);
  }
}
