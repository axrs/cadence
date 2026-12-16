@Timeout(Duration(minutes: 3))
library;

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart' hide Endpoint;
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

    group('in the transaction of a request', () {
      final subscription = WebhookSubscription(
        id: const SubscriptionId('sub_tx'),
        url: Uri.parse('https://hooks.example.com/in'),
        secrets: const ['whsec_test'],
        eventTypes: const {'order.paid'},
      );

      tearDown(() => pool.pool.execute('TRUNCATE cadence_webhook_subscriptions, cadence_webhook_attempts'));

      Future<WebhookSubscription?> stored() async => (await PgWebhookStore(pool).find(subscription.id)).valueOrNull;

      test('a save in a transaction that rolls back leaves no subscription', () async {
        final tx = (await pool.begin(const WorkOptions())).valueOrNull!;
        expect(await PgWebhookStore(pool, tx: tx).save(subscription), isA<Pass<void>>());
        await tx.rollback();
        expect(await stored(), isNull);
      });

      test('a save in a transaction that commits keeps the subscription', () async {
        final tx = (await pool.begin(const WorkOptions())).valueOrNull!;
        await PgWebhookStore(pool, tx: tx).save(subscription);
        await tx.commit();
        expect((await stored())?.url, subscription.url);
      });

      test('a save in a transaction that holds the only connection does not wait for a second one', () async {
        final one = PgPool.endpoint(
          container.endpoint,
          maxConnections: 1,
          sslMode: .disable,
          acquireTimeout: const Duration(seconds: 1),
        );
        addTearDown(one.close);
        final tx = (await one.begin(const WorkOptions(), lazy: false)).valueOrNull!;
        final saved = await PgWebhookStore(one, tx: tx).save(subscription);
        await tx.commit();
        expect(saved, isA<Pass<void>>());
        expect((await stored())?.id, subscription.id);
      });
    });
  });
}
