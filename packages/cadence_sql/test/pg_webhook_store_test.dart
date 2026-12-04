@Timeout(Duration(minutes: 3))
library;

import 'package:cadence_sql/cadence_sql.dart';
import 'package:cadence_sql/testing.dart';
import 'package:cadence_test/webhooks.dart';
import 'package:cadence_webhooks/cadence_webhooks.dart';
import 'package:test/test.dart';

import 'support/sql_files.dart';

/// A [PgWebhookStore] on empty tables. [close] empties the tables again.
final class PgWebhookStoreUnderTest implements WebhookStoreUnderTest {
  PgWebhookStoreUnderTest(this._pool) : _store = PgWebhookStore(_pool);

  final PgPool _pool;
  final PgWebhookStore _store;

  @override
  // The interface names the getter.
  // ignore: match-getter-setter-field-names
  SubscriptionStore get subscriptions => _store;

  @override
  // The interface names the getter.
  // ignore: match-getter-setter-field-names
  DeliveryStore get deliveries => _store;

  @override
  Future<void> close() => _pool.pool.execute('TRUNCATE cadence_webhook_subscriptions, cadence_webhook_attempts');
}

void main() {
  group('on Postgres', skip: skipWithoutRuntime, () {
    late PgContainer container;
    late PgPool pool;

    setUpAll(() async {
      container = await PgContainer.start();
      pool = PgPool.endpoint(container.endpoint, maxConnections: 4, sslMode: .disable);
      await applySqlFiles(pool, ['cadence_webhook_subscriptions.sql', 'cadence_webhook_attempts.sql']);
    });
    tearDownAll(() async {
      await pool.close();
      await container.stop();
    });

    runWebhookStoreConformance('PgWebhookStore', () async => PgWebhookStoreUnderTest(pool));

    test('a statement that fails gives UpstreamFailed, and does not throw', () async {
      await pool.pool.execute('ALTER TABLE cadence_webhook_attempts RENAME TO cadence_webhook_attempts_moved');
      addTearDown(
        () => pool.pool.execute('ALTER TABLE cadence_webhook_attempts_moved RENAME TO cadence_webhook_attempts'),
      );
      final result = await PgWebhookStore(pool).attempts(const SubscriptionId('sub_1'));
      expect(result.issuesOrNull?.first.code, 'cadence.upstream_failed');
    });
  });
}
