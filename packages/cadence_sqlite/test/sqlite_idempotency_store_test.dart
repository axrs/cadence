import 'dart:io';

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_sqlite/cadence_sqlite.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:test/test.dart';

/// A [SqliteIdempotencyStore] on one open transaction that writes. [close] rolls the transaction back.
final class SqliteIdempotencyStoreUnderTest implements IdempotencyStoreUnderTest {
  SqliteIdempotencyStoreUnderTest(this._tx, this._clock) : store = SqliteIdempotencyStore(_tx, clock: _clock);

  final SqliteTx _tx;
  final MkClock _clock;

  @override
  final SqliteIdempotencyStore store;

  @override
  void advance(Duration duration) => _clock.advance(duration);

  @override
  Future<void> close() => _tx.rollback();
}

const kKey = IdempotencyScopedKey(subject: 'usr_1', endpoint: 'CreateRefund', key: 'k1-0123456789abcdef');
const kLease = Duration(minutes: 1);
const kWrite = WorkOptions(readOnly: false);

/// The response of a refund, with a location and a time in its data.
StoredResponse _refund() => StoredResponse(
  status: 201,
  headers: const Headers.empty().add('location', '/refunds/ref_1'),
  data: {'id': 'ref_1', 'at': DataTimestamp(DateTime.utc(2026, 12, 8))},
  contract: 'OutgoingRefund',
);

void main() {
  late Directory dir;
  late SqliteDatabase db;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('cadence_sqlite_idempotency_');
    db = (await SqliteDatabase.open('${dir.path}/app.db')).valueOrNull!;
    await db.writer.script(File('lib/sql/sqlite/cadence_idempotency.sql').readAsStringSync());
  });

  tearDown(() async {
    await db.close();
    await dir.delete(recursive: true);
  });

  Future<SqliteTx> begin() async =>
      (await SqliteTx.begin(db, kWrite, queueTimeout: const Duration(seconds: 5))).valueOrNull!;

  runIdempotencyStoreConformance(
    'SqliteIdempotencyStore',
    () async => SqliteIdempotencyStoreUnderTest(await begin(), MkClock(DateTime.utc(2026, 12, 6))),
  );

  test('a second request with the same key begins after the commit of the first, and replays it', () async {
    final first = SqliteIdempotencyStore(await begin());
    expect((await first.claim(kKey, 'f1', lease: kLease)).valueOrNull, isA<Fresh>());
    final waiting = begin();
    expect((await first.complete(kKey, _refund(), retention: const Duration(hours: 1))).isPass, isTrue);
    expect((await first.tx.commit()).isPass, isTrue);
    final second = SqliteIdempotencyStore(await waiting);
    final replay = (await second.claim(kKey, 'f1', lease: kLease)).valueOrNull;
    expect(replay, isA<Replay>());
    final stored = (replay! as Replay).response;
    expect((stored.status, stored.headers.first('location')), (201, '/refunds/ref_1'));
    expect(stored.data, {'id': 'ref_1', 'at': '2026-12-08T00:00:00.000Z'});
    await second.tx.commit();
  });

  test('the table keeps the end of a lease in microseconds', () async {
    final at = DateTime.utc(2026, 12, 13, 9, 0, 0, 1, 2);
    final store = SqliteIdempotencyStore(await begin(), clock: MkClock(at));
    await store.claim(kKey, 'f1', lease: kLease);
    final row = (await store.tx.execute('SELECT expires_at FROM cadence_idempotency')).valueOrNull!.rows.single;
    expect(row['expires_at'], at.add(kLease).microsecondsSinceEpoch);
    await store.tx.rollback();
  });

  test('the migration changes a table of 0.1.15 to microseconds, and a live claim stays live', () async {
    final at = DateTime.utc(2026, 12, 13, 9);
    final setUp = await begin();
    await setUp.execute('DELETE FROM cadence_idempotency');
    await setUp.execute(
      'INSERT INTO cadence_idempotency (subject, endpoint, key, fingerprint, expires_at) VALUES (?1, ?2, ?3, ?4, ?5)',
      parameters: [kKey.subject, kKey.endpoint, kKey.key, 'f1', at.add(kLease).millisecondsSinceEpoch],
    );
    await setUp.commit();
    await db.writer.script(File('lib/sql/sqlite/cadence_idempotency_microseconds.sql').readAsStringSync());
    final store = SqliteIdempotencyStore(await begin(), clock: MkClock(at.add(const Duration(seconds: 30))));
    expect((await store.claim(kKey, 'f1', lease: kLease)).valueOrNull, isA<InProgress>());
    await store.tx.rollback();
  });

  test('a claim that rolls back leaves the key fresh', () async {
    final first = SqliteIdempotencyStore(await begin());
    await first.claim(kKey, 'f1', lease: kLease);
    await first.tx.rollback();
    final second = SqliteIdempotencyStore(await begin());
    expect((await second.claim(kKey, 'f1', lease: kLease)).valueOrNull, isA<Fresh>());
    await second.tx.rollback();
  });

  test('purge deletes the rows whose lease ended, a maximum of limit each time', () async {
    final clock = MkClock(DateTime.utc(2026, 12, 6));
    final store = SqliteIdempotencyStore(await begin(), clock: clock);
    await Future.forEach(
      ['a', 'b', 'c'],
      (name) => store.claim(
        IdempotencyScopedKey(subject: 'usr_1', endpoint: 'E', key: name),
        'f',
        lease: kLease,
      ),
    );
    expect((await store.purge(now: clock.now())).valueOrNull, 0);
    clock.advance(const Duration(minutes: 2));
    expect(
      [(await store.purge(now: clock.now(), limit: 2)).valueOrNull, (await store.purge(now: clock.now())).valueOrNull],
      [2, 1],
    );
    await store.tx.commit();
  });
}
