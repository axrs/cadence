/// The subscriptions and the log of outgoing webhooks in Postgres tables.
library;

import 'package:cadence_contract/cadence_contract.dart' hide Endpoint;
import 'package:cadence_webhooks/cadence_webhooks.dart';
import 'package:postgres/postgres.dart';

import 'pg_pool.dart';
import 'pg_statement.dart';

/// A [SubscriptionStore] and a [DeliveryStore] on the tables `cadence_webhook_subscriptions` and
/// `cadence_webhook_attempts`.
///
/// If you give a [tx] that writes, each statement runs in that transaction. Give the transaction of the request to a
/// store that a handler uses, so that a rollback of the request also discards its changes. If you do not give a [tx],
/// or the [tx] only reads or is closed, each statement runs in a transaction of its own. That transaction waits a
/// maximum of `PgPool.acquireTimeout` for a connection. The webhook worker runs outside a request, so give it a store
/// with no [tx].
///
/// Make the tables with the files
/// `lib/sql/postgres/cadence_webhook_subscriptions.sql` and `lib/sql/postgres/cadence_webhook_attempts.sql` of this
/// package. Delete the old attempts with [purge] in a scheduled job.
final class PgWebhookStore implements SubscriptionStore, DeliveryStore {
  /// Makes the store on the [pool], in the transaction [tx] if you give one.
  const PgWebhookStore(this.pool, {this.tx});

  /// The pool of the database.
  final PgPool pool;

  /// The transaction of the request, or `null`.
  final PgTx? tx;

  static const _columns = 'id, url, secrets, event_types, state, failing_since, disabled_at, disabled_reason';

  static final _save = Sql.named('''
INSERT INTO cadence_webhook_subscriptions ($_columns)
VALUES (@id, @url, @secrets:_text, @types:_text, @state, @failingSince, @disabledAt, @disabledReason)
ON CONFLICT (id) DO UPDATE SET url = EXCLUDED.url, secrets = EXCLUDED.secrets, event_types = EXCLUDED.event_types,
  state = EXCLUDED.state, failing_since = EXCLUDED.failing_since, disabled_at = EXCLUDED.disabled_at,
  disabled_reason = EXCLUDED.disabled_reason''');

  static final _find = Sql.named('SELECT $_columns FROM cadence_webhook_subscriptions WHERE id = @id');

  static final _enabledFor = Sql.named('''
SELECT $_columns FROM cadence_webhook_subscriptions
WHERE state = 'enabled' AND (event_types @> ARRAY[@type]::text[] OR event_types @> ARRAY['*']::text[])
ORDER BY id''');

  // The `CASE` keeps the first time of the failures. A delivery clears it.
  static final _outcome = Sql.named('''
UPDATE cadence_webhook_subscriptions
SET failing_since = CASE WHEN @delivered THEN NULL ELSE COALESCE(failing_since, @at) END
WHERE id = @id
RETURNING $_columns''');

  static final _disable = Sql.named('''
UPDATE cadence_webhook_subscriptions SET state = 'disabled', disabled_at = @at, disabled_reason = @reason
WHERE id = @id RETURNING 1''');

  static final _enable = Sql.named('''
UPDATE cadence_webhook_subscriptions
SET state = 'enabled', failing_since = NULL, disabled_at = NULL, disabled_reason = NULL
WHERE id = @id RETURNING 1''');

  static final _delete = Sql.named('DELETE FROM cadence_webhook_subscriptions WHERE id = @id RETURNING 1');

  static final _record = Sql.named('''
INSERT INTO cadence_webhook_attempts
  (subscription_id, message_id, event_type, attempt, started_at, outcome, status, error, duration_ms)
VALUES (@subscription, @message, @type, @attempt, @at, @outcome, @status, @error, @durationMs)''');

  static final _attempts = Sql.named('''
SELECT subscription_id, message_id, event_type, attempt, started_at, outcome, status, error, duration_ms
FROM cadence_webhook_attempts WHERE subscription_id = @subscription
ORDER BY started_at DESC LIMIT @limit''');

  static final _purge = Sql.named('DELETE FROM cadence_webhook_attempts WHERE started_at < @before');

  @override
  Future<Checked<void>> save(WebhookSubscription subscription) async => (await _run(_save, {
    'id': subscription.id,
    'url': '${subscription.url}',
    'secrets': subscription.secrets,
    'types': subscription.eventTypes.toList(),
    'state': subscription.state.name,
    'failingSince': subscription.failingSince?.toUtc(),
    'disabledAt': subscription.disabledAt?.toUtc(),
    'disabledReason': subscription.disabledReason,
  })).map((_) {});

  @override
  Future<Checked<WebhookSubscription?>> find(SubscriptionId id) async =>
      (await _run(_find, {'id': id})).map((rows) => rows.map(_subscriptionOf).firstOrNull);

  @override
  Future<Checked<List<WebhookSubscription>>> enabledFor(String eventType) async =>
      (await _run(_enabledFor, {'type': eventType})).map((rows) => [for (final row in rows) _subscriptionOf(row)]);

  @override
  Future<Checked<WebhookSubscription>> recordOutcome(
    String id, {
    required bool delivered,
    required DateTime at,
  }) async => (await _run(_outcome, {'id': id, 'delivered': delivered, 'at': at.toUtc()})).andThen(
    (rows) => switch (rows.map(_subscriptionOf).firstOrNull) {
      final found? => Pass(found),
      null => _notFound(id),
    },
  );

  @override
  Future<Checked<void>> disable(SubscriptionId id, {required DateTime at, required String reason}) async =>
      _changed(id, await _run(_disable, {'id': id, 'at': at.toUtc(), 'reason': reason}));

  @override
  Future<Checked<void>> enable(SubscriptionId id) async => _changed(id, await _run(_enable, {'id': id}));

  @override
  Future<Checked<void>> delete(SubscriptionId id) async => _changed(id, await _run(_delete, {'id': id}));

  @override
  Future<Checked<void>> record(WebhookAttempt attempt) async => (await _run(_record, {
    'subscription': attempt.subscriptionId,
    'message': attempt.messageId,
    'type': attempt.eventType,
    'attempt': attempt.attempt,
    'at': attempt.at.toUtc(),
    'outcome': attempt.outcome.name,
    'status': attempt.status,
    'error': attempt.error,
    'durationMs': attempt.duration.inMilliseconds,
  })).map((_) {});

  @override
  Future<Checked<List<WebhookAttempt>>> attempts(SubscriptionId subscriptionId, {int limit = 50}) async =>
      (await _run(_attempts, {'subscription': subscriptionId, 'limit': limit})).map(
        (rows) => [for (final row in rows) _attemptOf(row)],
      );

  @override
  Future<Checked<int>> purge({required DateTime before}) async =>
      (await _run(_purge, {'before': before.toUtc()})).map((result) => result.affectedRows);

  /// Runs one statement in the open [tx], or else in a transaction of its own. A failure of a statement is a `Fail`
  /// with `UpstreamFailed`. This method does not throw.
  Future<Checked<Result>> _run(Sql statement, Map<String, Object?> parameters) =>
      runStatement((pool: pool, tx: tx), statement, parameters);

  static Checked<void> _changed(String id, Checked<Result> result) =>
      result.andThen((rows) => rows.isEmpty ? _notFound(id) : const Pass(null));

  static Checked<T> _notFound<T>(String id) => Fail(Issues.single(NotFound('subscription', id: id)));

  static WebhookSubscription _subscriptionOf(ResultRow row) {
    final [id, url, secrets, eventTypes, state, failingSince, disabledAt, disabledReason] = row;
    return .new(
      id: SubscriptionId(id! as String),
      url: Uri.parse(url! as String),
      secrets: (secrets! as List<Object?>).cast(),
      eventTypes: (eventTypes! as List<Object?>).cast<String>().toSet(),
      state: SubscriptionState.values.byName(state! as String),
      failingSince: (failingSince as DateTime?)?.toUtc(),
      disabledAt: (disabledAt as DateTime?)?.toUtc(),
      disabledReason: disabledReason as String?,
    );
  }

  static WebhookAttempt _attemptOf(ResultRow row) {
    final [subscriptionId, messageId, eventType, attempt, at, outcome, status, error, durationMs] = row;
    return .new(
      subscriptionId: SubscriptionId(subscriptionId! as String),
      messageId: MessageId(messageId! as String),
      eventType: eventType! as String,
      attempt: attempt! as int,
      at: (at! as DateTime).toUtc(),
      outcome: AttemptOutcome.values.byName(outcome! as String),
      status: status as int?,
      error: error as String?,
      duration: Duration(milliseconds: durationMs! as int),
    );
  }
}
