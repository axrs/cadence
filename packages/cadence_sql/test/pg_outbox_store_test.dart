@Timeout(Duration(minutes: 3))
library;

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart' hide Endpoint;
import 'package:cadence_sql/cadence_sql.dart';
import 'package:cadence_sql/testing.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:postgres/postgres.dart';
import 'package:test/test.dart';

final start = DateTime.utc(2026, 12, 8, 9);
const lease = Duration(minutes: 2);
const grace = Duration(seconds: 30);

EffectEnvelope envelope(String id, {Duration after = Duration.zero, bool eager = false, String? orderingKey}) =>
    EffectEnvelope(
      effectId: id,
      type: 'ProductCreated',
      data: {'id': 'prd_$id', 'at': DataTimestamp(start), 'price': DataDecimal.parse('19.90').valueOrNull},
      eager: eager,
      requestId: 'req_$id',
      endpoint: 'CreateProduct',
      recordedAt: start.add(after),
      orderingKey: orderingKey,
      traceId: 'trace_$id',
      traceparent: '00-4bf92f3577b34da6a3ce929d0e0e4736-00f067aa0ba902b7-01',
      subject: 'usr_1',
      version: '1',
    );

void main() {
  group('on Postgres', skip: skipWithoutRuntime, () {
    late PostgresContainer container;
    late PgPool pool;
    late MkClock clock;
    final open = <PgTx>[];

    setUpAll(() async {
      container = await PostgresContainer.start();
      pool = PgPool.endpoint(container.endpoint, maxConnections: 4, sslMode: SslMode.disable);
      // Make the table of an earlier version, with no `traceparent` column. The schema adds the column.
      await pool.pool.execute(
        'CREATE TABLE cadence_outbox (effect_id text PRIMARY KEY, type text NOT NULL, data jsonb, '
        'eager boolean NOT NULL, request_id text NOT NULL, endpoint text NOT NULL, recorded_at timestamptz NOT NULL, '
        'ordering_key text, trace_id text, subject text, version text, '
        "status text NOT NULL DEFAULT 'pending', attempts integer NOT NULL DEFAULT 0, due_at timestamptz NOT NULL, "
        'lease_until timestamptz, issues jsonb)',
      );
      for (final statement in PgOutboxStore.schema) {
        await pool.pool.execute(statement);
      }
    });
    tearDownAll(() async {
      await pool.close();
      await container.stop();
    });
    setUp(() async {
      clock = MkClock(start);
      await pool.pool.execute('TRUNCATE cadence_outbox');
    });
    // Roll back each transaction that a test left open. Else the next `TRUNCATE` waits for its locks.
    tearDown(() async {
      for (final tx in open) {
        if (!tx.closed) await tx.rollback();
      }
      open.clear();
    });

    Future<PgOutboxStore> storeIn() async {
      final tx = (await pool.begin(const WorkOptions())).valueOrNull!;
      open.add(tx);
      return PgOutboxStore(tx, clock: clock);
    }

    /// Runs [body] in a new transaction, and commits it.
    Future<T> committed<T>(Future<T> Function(PgOutboxStore store) body) async {
      final store = await storeIn();
      final result = await body(store);
      expect((await store.tx.commit()).isPass, isTrue);
      return result;
    }

    Future<List<String>> claimIds({int limit = 10}) => committed((store) async {
      final claimed = await store.claim(limit: limit, lease: lease, eagerGrace: grace);
      return [for (final entry in claimed.valueOrNull!) '${entry.envelope.effectId}#${entry.attempt}'];
    });

    Future<void> append(List<EffectEnvelope> envelopes) =>
        committed((store) async => expect((await store.append(envelopes)).issuesOrNull, isNull));

    test('a claim gives the entries in the sequence of their record time, with their envelope', () async {
      await append([
        envelope('b', after: const Duration(seconds: 2)),
        envelope('a', after: const Duration(seconds: 1)),
      ]);
      clock.advance(const Duration(seconds: 5));
      final entries = await committed(
        (store) async => (await store.claim(limit: 10, lease: lease, eagerGrace: grace)).valueOrNull!,
      );
      expect([for (final entry in entries) entry.envelope.effectId], ['a', 'b']);
      final first = entries.first;
      expect((first.attempt, first.issues), (1, null));
      expect(first.envelope.recordedAt, start.add(const Duration(seconds: 1)));
      expect(
        (first.envelope.subject, first.envelope.version, first.envelope.endpoint, first.envelope.traceId),
        ('usr_1', '1', 'CreateProduct', 'trace_a'),
      );
      expect(first.envelope.traceparent, '00-4bf92f3577b34da6a3ce929d0e0e4736-00f067aa0ba902b7-01');
      // The store keeps the Data as JSON, so the timestamp and the decimal are text.
      expect(first.envelope.data, {'id': 'prd_a', 'at': '2026-12-08T09:00:00.000Z', 'price': '19.90'});
    });

    test('a claimed entry waits for the end of its lease, and the next claim adds an attempt', () async {
      await append([envelope('a')]);
      expect(await claimIds(), ['a#1']);
      expect(await claimIds(), isEmpty);
      clock.advance(lease);
      expect(await claimIds(), ['a#2']);
    });

    test('the limit and the time of a due entry hold', () async {
      clock.advance(const Duration(seconds: 5));
      await append([envelope('a'), envelope('b', after: const Duration(seconds: 1)), envelope('c', after: lease)]);
      expect(await claimIds(limit: 1), ['a#1']);
      expect(await claimIds(), ['b#1']);
      clock.advance(lease);
      expect(await claimIds(), ['a#2', 'b#2', 'c#1']);
    });

    test('an eager entry waits for its grace before the first claim', () async {
      await append([envelope('a', eager: true)]);
      clock.advance(grace - const Duration(seconds: 1));
      expect(await claimIds(), isEmpty);
      clock.advance(const Duration(seconds: 1));
      expect(await claimIds(), ['a#1']);
    });

    test('an ordering key keeps its sequence until the earlier entry is delivered or dead', () async {
      await append([
        envelope('a1', orderingKey: 'prd_1'),
        envelope('a2', after: const Duration(seconds: 1), orderingKey: 'prd_1'),
        envelope('a3', after: const Duration(seconds: 2), orderingKey: 'prd_1'),
        envelope('b1', after: const Duration(seconds: 3), orderingKey: 'prd_2'),
      ]);
      clock.advance(const Duration(seconds: 5));
      expect(await claimIds(), ['a1#1', 'b1#1']);
      await committed((store) => store.delivered('a1'));
      expect(await claimIds(), ['a2#1']);
      await committed((store) => store.dead('a2', issues: Issues.single(const UpstreamFailed('payments'))));
      expect(await claimIds(), ['a3#1']);
    });

    test('retryLater makes the entry due later, with the issues of the attempt', () async {
      await append([envelope('a')]);
      await claimIds();
      final issues = Issues.single(const NotFound('product', 'prd_a'));
      final later = start.add(const Duration(minutes: 5));
      expect((await committed((store) => store.retryLater('a', at: later, issues: issues))).isPass, isTrue);
      clock.advance(const Duration(minutes: 4));
      expect(await claimIds(), isEmpty);
      clock.advance(const Duration(minutes: 1));
      final entry = (await committed(
        (store) async => (await store.claim(limit: 10, lease: lease, eagerGrace: grace)).valueOrNull!,
      )).single;
      expect(entry.attempt, 2);
      final stored = entry.issues!.single;
      expect((stored.code, stored.kind.status), ('cadence.not_found', 404));
      expect(stored.params, issues.single.params);
      expect(stored.kind, isA<StoredIssue>());
    });

    test('a delivered entry and a dead entry are not claimed again, and the dead entry keeps its issues', () async {
      await append([envelope('a'), envelope('b')]);
      await claimIds();
      await committed((store) => store.delivered('a'));
      await committed((store) => store.dead('b', issues: Issues.single(Unexpected(StateError('no route')))));
      clock.advance(lease);
      expect(await claimIds(), isEmpty);
      final rows = await pool.pool.execute("SELECT status, issues FROM cadence_outbox WHERE effect_id = 'b'");
      final [status, json] = rows.single;
      expect(status, 'dead');
      expect(StoredIssue.fromJson(json)!.single.visibility, Visibility.internal);
    });

    test('an unknown entry is NotFound', () async {
      final store = await storeIn();
      expect((await store.delivered('none')).issuesOrNull!.single.kind, isA<NotFound>());
      final issues = Issues.single(const UpstreamFailed('payments'));
      expect((await store.retryLater('none', at: start, issues: issues)).issuesOrNull!.single.kind, isA<NotFound>());
      expect((await store.dead('none', issues: issues)).issuesOrNull!.single.kind, isA<NotFound>());
    });

    test('a second entry with the same effect id is a Conflict', () async {
      await append([envelope('a')]);
      final store = await storeIn();
      final again = await store.append([envelope('a')]);
      expect(again.issuesOrNull!.single.kind, isA<Conflict>().having((c) => c.reason, 'reason', 'duplicate_effect'));
      final twice = await (await storeIn()).append([envelope('b'), envelope('b')]);
      expect(twice.issuesOrNull!.single.kind, isA<Conflict>());
    });

    test('a rollback of the request removes its entries', () async {
      final store = await storeIn();
      await store.append([envelope('a')]);
      await store.tx.rollback();
      expect(await claimIds(), isEmpty);
    });

    test('two relays at the same time claim different entries, and do not wait for each other', () async {
      await append([
        for (final id in ['a', 'b', 'c', 'd']) envelope(id),
      ]);
      final first = await storeIn();
      final second = await storeIn();
      final mine = (await first.claim(limit: 2, lease: lease, eagerGrace: grace)).valueOrNull!;
      final theirs = (await second.claim(limit: 10, lease: lease, eagerGrace: grace)).valueOrNull!;
      expect([for (final entry in mine) entry.envelope.effectId], ['a', 'b']);
      expect([for (final entry in theirs) entry.envelope.effectId], ['c', 'd']);
    });

    test('a closed work refuses each call', () async {
      final unit = SqlUnitOfWork<PgPool, PgOutboxStore, PgTx>(
        begin: (pool, options) => pool.begin(options),
        bind: (pool, tx, work) => PgOutboxStore(tx, work: work),
        commit: (tx) => tx.commit(),
        rollback: (tx) => tx.rollback(),
      );
      final work = (await unit.begin(pool, requestId: 'req_1')).valueOrNull!;
      await work.commit();
      final store = work.dependencies;
      expect((await store.append([envelope('a')])).issuesOrNull!.single.kind, isA<WorkClosed>());
      expect((await store.claim(limit: 1, lease: lease, eagerGrace: grace)).isPass, isFalse);
      expect((await store.delivered('a')).issuesOrNull!.single.kind, isA<WorkClosed>());
    });
  });
}
