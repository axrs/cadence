@Timeout(Duration(minutes: 3))
library;

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart' hide Endpoint;
import 'package:cadence_sql/cadence_sql.dart';
import 'package:cadence_sql/src/pg_pool.dart' show beginStatement, timeoutStatement;
import 'package:cadence_sql/testing.dart';
import 'package:postgres/postgres.dart';
import 'package:test/test.dart';

import 'support/held_transaction.dart';

/// The request dependencies of the tests: one store of names on the transaction of the work.
final class Names {
  Names(this.tx, this.work);

  final PgTx tx;
  final Work<Names> work;

  Future<Checked<void>> add(String name) async => switch (work.check()) {
    Fail(:final issues) => Fail(issues),
    Pass() => (await tx.execute(
      Sql.named('INSERT INTO names (name) VALUES (@name)'),
      parameters: {'name': name},
    )).map((_) {}),
  };
}

final class Root {
  Root(this.pool);

  final PgPool pool;
}

Future<int> count(PgPool pool) async {
  final rows = await pool.pool.execute('SELECT count(*) FROM names');
  return rows.single.single! as int;
}

String? serverCode(Checked<Object?> result) =>
    ((result.issuesOrNull!.single.kind as Unexpected).error as ServerException).code;

void main() {
  group('statements', () {
    test('BEGIN has the isolation and the read-only mode of the options', () {
      expect(beginStatement(const WorkOptions()), 'BEGIN');
      expect(
        beginStatement(const WorkOptions(isolation: .serializable, readOnly: true)),
        'BEGIN ISOLATION LEVEL SERIALIZABLE READ ONLY',
      );
      expect(
        beginStatement(const WorkOptions(isolation: .readCommitted)),
        'BEGIN ISOLATION LEVEL READ COMMITTED',
      );
      expect(
        beginStatement(const WorkOptions(isolation: .repeatableRead, readOnly: false)),
        'BEGIN ISOLATION LEVEL REPEATABLE READ READ WRITE',
      );
    });

    test('the timeout is 1 ms at least, because 0 is no limit', () {
      expect(timeoutStatement(const Duration(seconds: 2)), 'SET LOCAL statement_timeout = 2000');
      expect(timeoutStatement(.zero), 'SET LOCAL statement_timeout = 1');
    });
  });

  test('a pool that cannot connect gives Unavailable', () async {
    final pool = PgPool.endpoint(
      Endpoint(host: '127.0.0.1', port: 1, database: 'none'),
      sslMode: .disable,
    );
    final begun = await pool.begin(const WorkOptions(), lazy: false);
    expect(begun.issuesOrNull!.single.kind, isA<Unavailable>());
    final lazy = (await pool.begin(const WorkOptions())).valueOrNull!;
    expect((await lazy.execute('SELECT 1')).issuesOrNull!.single.kind, isA<Unavailable>());
    expect((await lazy.commit()).issuesOrNull!.single.kind, isA<Unavailable>());
    await pool.close();
  });

  group('on Postgres', skip: skipWithoutRuntime, () {
    late PgContainer container;
    late PgPool pool;

    setUpAll(() async {
      container = await PgContainer.start();
      pool = PgPool.endpoint(container.endpoint, maxConnections: 4, sslMode: .disable);
      await pool.pool.execute('CREATE TABLE names (name text PRIMARY KEY)');
    });
    tearDownAll(() async {
      await pool.close();
      await container.stop();
    });
    setUp(() => pool.pool.execute('TRUNCATE names'));

    Future<PgTx> begin([WorkOptions options = const WorkOptions()]) async => (await pool.begin(options)).valueOrNull!;

    Future<List<Object?>> names() async =>
        (await pool.pool.execute('SELECT name FROM names')).map((row) => row.single).toList();

    test('a commit keeps the writes', () async {
      final kept = await begin();
      expect((await kept.execute("INSERT INTO names VALUES ('kept')")).isPass, isTrue);
      expect((await kept.commit()).isPass, isTrue);
      expect(await names(), ['kept']);
    });

    test('a rollback discards the writes', () async {
      final discarded = await begin();
      await discarded.execute("INSERT INTO names VALUES ('discarded')");
      expect((await discarded.rollback()).isPass, isTrue);
      expect(await names(), isEmpty);
    });

    test('two open transactions do not see the uncommitted writes of each other', () async {
      final a = await begin();
      final b = await begin();
      await a.execute("INSERT INTO names VALUES ('a')");
      await b.execute("INSERT INTO names VALUES ('b')");
      final seen = await b.execute('SELECT name FROM names');
      expect(seen.valueOrNull!.map((row) => row.single), ['b']);
      await a.commit();
      await b.rollback();
      expect(await count(pool), 1);
    });

    test('a lazy transaction takes no connection before its first statement', () async {
      final small = PgPool.endpoint(container.endpoint, maxConnections: 1, sslMode: .disable);
      final first = (await small.begin(const WorkOptions())).valueOrNull!;
      await first.execute('SELECT 1');
      // The only connection is in use. A lazy transaction still begins, and closes with no statement.
      final second = (await small.begin(const WorkOptions())).valueOrNull!;
      expect((second.begun, first.begun), (false, true));
      expect((await second.commit()).isPass, isTrue);
      expect((await first.rollback()).isPass, isTrue);
      await small.close();
    });

    test('a transaction that gets no connection in time gives Unavailable, and does not wait more', () async {
      final small = PgPool.endpoint(
        container.endpoint,
        maxConnections: 1,
        sslMode: .disable,
        acquireTimeout: const Duration(milliseconds: 100),
      );
      final first = await heldTransaction(small);
      final second = (await small.begin(const WorkOptions())).valueOrNull!;
      final clock = Stopwatch()..start();
      final waited = await second.execute('SELECT 1');
      expect(
        waited.issuesOrNull!.single.kind,
        isA<Unavailable>().having((u) => u.retryAfter, 'retryAfter', PgPool.retryAfter),
      );
      expect((await second.commit()).issuesOrNull!.single.kind, isA<Unavailable>());
      expect(clock.elapsed, lessThan(const Duration(seconds: 2)));
      await first.rollback();
      await small.close();
    });

    test('after a transaction ends, the pool gives its connection to the next transaction', () async {
      final small = PgPool.endpoint(container.endpoint, maxConnections: 1, sslMode: .disable);
      addTearDown(small.close);
      final first = await heldTransaction(small);
      expect((await first.rollback()).isPass, isTrue);
      final next = (await small.begin(const WorkOptions())).valueOrNull!;
      expect((await next.execute('SELECT 1')).isPass, isTrue);
      await next.rollback();
    });

    test('a transaction that is not lazy takes its connection at begin', () async {
      final tx = (await pool.begin(const WorkOptions(), lazy: false)).valueOrNull!;
      expect(tx.begun, isTrue);
      expect('$tx', 'PgTx(begun)');
      await tx.rollback();
      expect('$tx', 'PgTx(closed)');
    });

    test('the isolation and the read-only mode go to the transaction', () async {
      final tx = await begin(const WorkOptions(isolation: .serializable, readOnly: true));
      final isolation = await tx.execute('SHOW transaction_isolation');
      final readOnly = await tx.execute('SHOW transaction_read_only');
      expect((isolation.valueOrNull!.single.single, readOnly.valueOrNull!.single.single), ('serializable', 'on'));
      await tx.rollback();
    });

    test('a read-only transaction refuses writes', () async {
      final tx = await begin(const WorkOptions(readOnly: true));
      final write = await tx.execute("INSERT INTO names VALUES ('no')");
      expect(serverCode(write), '25006');
      await tx.rollback();
      expect(await count(pool), 0);
    });

    test('the timeout stops a slow statement', () async {
      final tx = await begin(const WorkOptions(timeout: Duration(milliseconds: 50)));
      expect(serverCode(await tx.execute('SELECT pg_sleep(2)')), '57014');
      await tx.rollback();
    });

    test('a commit after a failed statement rolls back, and fails', () async {
      final tx = await begin();
      await tx.execute("INSERT INTO names VALUES ('lost')");
      expect((await tx.execute('SELECT * FROM missing')).isPass, isFalse);
      final commit = await tx.commit();
      expect((commit.issuesOrNull!.single.kind as Unexpected).error, isA<StateError>());
      expect(await count(pool), 0);
      // The connection goes back to the pool in a clean state.
      expect(await count(pool), 0);
    });

    test('a closed transaction refuses statements and a second close', () async {
      final tx = await begin();
      await tx.commit();
      expect((await tx.execute('SELECT 1')).isPass, isFalse);
      expect((await tx.commit()).isPass, isFalse);
      expect((await tx.rollback()).isPass, isFalse);
    });

    group('PgUnitOfWork', () {
      final work = PgUnitOfWork<Root, Names, PgTx>(
        begin: (root, options) => root.pool.begin(options),
        bind: (root, tx, work) => Names(tx, work),
        commit: (tx) => tx.commit(),
        rollback: (tx) => tx.rollback(),
      );

      test('binds the stores to one transaction for each work', () async {
        final root = Root(pool);
        final a = (await work.begin(root, requestId: 'req_a')).valueOrNull!;
        final b = (await work.begin(root, requestId: 'req_b')).valueOrNull!;
        await Future.wait([
          Work.runIn(a, () => a.deps.add('a')),
          Work.runIn(b, () => b.deps.add('b')),
        ]);
        expect(a.deps.tx, isNot(same(b.deps.tx)));
        expect((await a.commit()).isPass, isTrue);
        expect((await b.rollback()).isPass, isTrue);
        expect(await count(pool), 1);
      });

      test('gives the request id to the work, and has a name and the default retry', () async {
        final w = (await work.begin(Root(pool), requestId: 'req_a')).valueOrNull!;
        addTearDown(w.rollback);
        expect(w.id, 'req_a');
        expect('$work', 'PgUnitOfWork<Root, Names, PgTx>');
        expect((work.retry.attempts, work.unbound), (3, null));
      });

      test('a store refuses a call on a closed work', () async {
        final w = (await work.begin(Root(pool), requestId: 'req_c')).valueOrNull!;
        await w.commit();
        final late = await Work.runIn(w, () => w.deps.add('late'));
        expect(late.issuesOrNull!.single.kind, isA<WorkClosed>());
        expect(await count(pool), 0);
      });

      test('the options of the work go to the transaction', () async {
        final w = (await work.begin(
          Root(pool),
          requestId: 'req_d',
          options: const WorkOptions(readOnly: true),
        )).valueOrNull!;
        expect(w.deps.tx.options.readOnly, isTrue);
        final write = await Work.runIn(w, () => w.deps.add('no'));
        expect(serverCode(write), '25006');
        await w.rollback();
      });
    });
  });
}
