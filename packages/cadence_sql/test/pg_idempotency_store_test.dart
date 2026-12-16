@Timeout(Duration(minutes: 3))
library;

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart' hide Endpoint;
import 'package:cadence_sql/cadence_sql.dart';
import 'package:cadence_sql/testing.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:test/test.dart';

import 'support/sql_files.dart';

/// A [PgIdempotencyStore] on one open transaction. [close] rolls the transaction back.
final class PgIdempotencyStoreUnderTest implements IdempotencyStoreUnderTest {
  PgIdempotencyStoreUnderTest(this._tx, this._clock) : store = PgIdempotencyStore(_tx, clock: _clock);

  final PgTx _tx;
  final MkClock _clock;

  @override
  final PgIdempotencyStore store;

  @override
  void advance(Duration duration) => _clock.advance(duration);

  @override
  Future<void> close() async => _tx.rollback();
}

const key = IdempotencyScopedKey(subject: 'usr_1', endpoint: 'CreateRefund', key: 'k1-0123456789abcdef');
const lease = Duration(minutes: 1);
final response = StoredResponse(
  status: 201,
  headers: const Headers.empty().add('location', '/refunds/ref_1'),
  data: {'id': 'ref_1', 'at': DataTimestamp(DateTime.utc(2026, 12, 8))},
  contract: 'OutgoingRefund',
);

/// Claims [count] keys of the subject usr_1, each with the fingerprint f1.
Future<void> _claimOld(PgIdempotencyStore store, {required int count, required Duration lease}) => Future.forEach(
  List.generate(
    count,
    (i) => IdempotencyScopedKey(subject: 'usr_1', endpoint: 'CreateRefund', key: 'old-$i-0123456789abcdef'),
  ),
  (old) => store.claim(old, 'f1', lease: lease),
);

void main() {
  group('on Postgres', skip: skipWithoutRuntime, () {
    late PgContainer container;
    late PgPool pool;

    setUpAll(() async {
      container = await PgContainer.start();
      pool = PgPool.endpoint(container.endpoint, maxConnections: 4, sslMode: .disable);
      await applySqlFiles(pool, ['cadence_idempotency.sql']);
    });
    tearDownAll(() async {
      await pool.close();
      await container.stop();
    });
    setUp(() => pool.pool.execute('TRUNCATE cadence_idempotency'));

    runIdempotencyStoreConformance('PgIdempotencyStore', () async {
      final tx = (await pool.begin(const WorkOptions())).valueOrNull!;
      return PgIdempotencyStoreUnderTest(tx, MkClock(DateTime.utc(2026, 12, 6)));
    });

    // Roll back each transaction that a test left open. Else the next `TRUNCATE` waits for its locks.
    final open = <PgTx>[];
    tearDown(() async {
      for (final tx in open) {
        if (!tx.closed) await tx.rollback();
      }
      open.clear();
    });

    Future<PgIdempotencyStore> storeIn([WorkOptions options = const WorkOptions()]) async {
      final tx = (await pool.begin(options)).valueOrNull!;
      open.add(tx);
      return PgIdempotencyStore(tx);
    }

    test('a concurrent claim waits for the first request, and replays its committed response', () async {
      final first = await storeIn();
      final second = await storeIn();
      expect((await first.claim(key, 'f1', lease: lease)).valueOrNull, isA<Fresh>());
      final waiting = second.claim(key, 'f1', lease: lease);
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect((await first.complete(key, response, retention: const Duration(hours: 1))).isPass, isTrue);
      await first.tx.commit();
      final replay = (await waiting).valueOrNull! as Replay;
      expect((replay.response.status, replay.response.contract), (201, 'OutgoingRefund'));
      expect(replay.response.headers.first('location'), '/refunds/ref_1');
      // The store keeps the Data as JSON, so the timestamp is text.
      expect(replay.response.data, {'id': 'ref_1', 'at': '2026-12-08T00:00:00.000Z'});
      await second.tx.rollback();
    });

    test('a claim of a live key locks the row, so a delete in another work waits for it', () async {
      final setup = await storeIn();
      expect((await setup.claim(key, 'f1', lease: lease)).valueOrNull, isA<Fresh>());
      await setup.tx.commit();
      final claimer = await storeIn();
      expect((await claimer.claim(key, 'f1', lease: lease)).valueOrNull, isA<InProgress>());
      final deleter = await storeIn();
      var deleted = false;
      final delete = deleter.release(key).then((result) => deleted = result.isPass);
      await Future<void>.delayed(const Duration(milliseconds: 200));
      expect(deleted, isFalse, reason: 'the claim holds the lock of the row until its work ends');
      await claimer.tx.commit();
      await delete;
      expect(deleted, isTrue);
      await deleter.tx.commit();
    });

    test('after a rollback of the first request, a concurrent claim is Fresh', () async {
      final first = await storeIn();
      final second = await storeIn();
      await first.claim(key, 'f1', lease: lease);
      final waiting = second.claim(key, 'f2', lease: lease);
      await Future<void>.delayed(const Duration(milliseconds: 100));
      await first.tx.rollback();
      expect((await waiting).valueOrNull, isA<Fresh>());
      await second.tx.rollback();
    });

    test('with repeatable read, a concurrent claim is a concurrent update', () async {
      final first = await storeIn();
      final second = await storeIn(const WorkOptions(isolation: .repeatableRead));
      // The second transaction takes its snapshot before the first commits.
      await second.tx.execute('SELECT 1');
      await first.claim(key, 'f1', lease: lease);
      final waiting = second.claim(key, 'f1', lease: lease);
      await first.complete(key, response, retention: const Duration(hours: 1));
      await first.tx.commit();
      final conflict = (await waiting).issuesOrNull!.single.kind;
      expect(conflict, isA<Conflict>().having((c) => c.reason, 'reason', 'concurrent_update'));
      await second.tx.rollback();
    });

    test('a release after the rollback does nothing, and a release in the work removes the claim', () async {
      final rolledBack = await storeIn();
      await rolledBack.claim(key, 'f1', lease: lease);
      await rolledBack.tx.rollback();
      expect((await rolledBack.release(key)).isPass, isTrue);
      final released = await storeIn();
      await released.claim(key, 'f1', lease: lease);
      expect((await released.release(key)).isPass, isTrue);
      await released.tx.commit();
      expect(await pool.pool.execute('SELECT * FROM cadence_idempotency'), isEmpty);
    });

    test('purge deletes the ended rows in batches, and keeps the live rows', () async {
      final clock = MkClock(DateTime.utc(2026, 12, 8));
      final tx = (await pool.begin(const WorkOptions())).valueOrNull!;
      open.add(tx);
      final store = PgIdempotencyStore(tx, clock: clock);
      await _claimOld(store, count: 5, lease: lease);
      await store.claim(key, 'f1', lease: lease);
      await store.complete(key, response, retention: const Duration(hours: 24));
      clock.advance(const Duration(hours: 1));
      expect((await store.purge(now: clock.now(), limit: 3)).valueOrNull, 3);
      expect((await store.purge(now: clock.now(), limit: 3)).valueOrNull, 2);
      expect((await store.purge(now: clock.now())).valueOrNull, 0);
      expect((await store.claim(key, 'f1', lease: lease)).valueOrNull, isA<Replay>());
      clock.advance(const Duration(hours: 24));
      expect((await store.purge(now: clock.now())).valueOrNull, 1);
    });

    test('purge does not wait for a row that an open request locked', () async {
      final clock = MkClock(DateTime.utc(2026, 12, 8));
      final setup = PgIdempotencyStore((await pool.begin(const WorkOptions())).valueOrNull!, clock: clock);
      await setup.claim(key, 'f1', lease: lease);
      await setup.tx.commit();
      clock.advance(lease);
      final request = await storeIn();
      // The request claims the ended key again, and holds the lock of its row.
      expect(
        (await PgIdempotencyStore(request.tx, clock: clock).claim(key, 'f2', lease: lease)).valueOrNull,
        isA<Fresh>(),
      );
      final cleanup = PgIdempotencyStore((await pool.begin(const WorkOptions())).valueOrNull!, clock: clock);
      open.add(cleanup.tx);
      expect((await cleanup.purge(now: clock.now())).valueOrNull, 0);
    });

    test('a completion with no live claim is NotFound, and a closed work refuses a claim', () async {
      final store = await storeIn();
      final missing = await store.complete(key, response, retention: const Duration(hours: 1));
      expect(missing.issuesOrNull!.single.kind, isA<NotFound>());
      await store.tx.rollback();
      final unit = PgUnitOfWork<PgPool, PgIdempotencyStore, PgTx>(
        begin: (pool, options) => pool.begin(options),
        bind: (pool, tx, work) => PgIdempotencyStore(tx, work: work),
        commit: (tx) => tx.commit(),
        rollback: (tx) => tx.rollback(),
      );
      final work = (await unit.begin(pool, requestId: 'req_1')).valueOrNull!;
      await work.commit();
      final refused = await work.deps.claim(key, 'f1', lease: lease);
      expect(refused.issuesOrNull!.single.kind, isA<WorkClosed>());
    });
  });
}
