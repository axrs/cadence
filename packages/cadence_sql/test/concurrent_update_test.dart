@Timeout(Duration(minutes: 3))
library;

import 'dart:async';
import 'dart:convert';

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart' hide Endpoint;
import 'package:cadence_contract/cadence_contract.dart' as contract show Endpoint;
import 'package:cadence_sql/cadence_sql.dart';
import 'package:cadence_sql/testing.dart';
import 'package:postgres/postgres.dart';
import 'package:test/test.dart';

import 'support/held_transaction.dart';

/// The root of the app: the pool, and a barrier that makes the first attempts of two requests read before they
/// write.
final class Root {
  Root(this.pool);

  final PgPool pool;
  final _both = Completer<void>();
  var _arrived = 0;
  var handled = 0;

  Future<void> barrier() {
    if (!_both.isCompleted && ++_arrived == 2) _both.complete();
    return _both.future;
  }
}

/// The request dependencies: the root, and the transaction of the work.
final class Deps {
  Deps(this.root, this.tx, this.work);

  final Root root;
  final PgTx tx;
  final Work<Deps> work;

  Future<Checked<Result>> execute(Object query, {Object? parameters}) async => switch (work.check()) {
    Fail(:final issues) => Fail(issues),
    Pass() => await tx.execute(query, parameters: parameters),
  };
}

Checked<String> readText(ObjectReader f) {
  final text = f.required('text', const TextRule());
  return f.build(() => text.value);
}

Checked<String> readName(RequestReader r) {
  final body = r.body(const ObjectRule(readText));
  return r.build(() => body.value);
}

/// Counts the names, waits at the barrier, and adds the name with the count. Each request reads what the other
/// writes, so one of two concurrent requests fails as a concurrent update.
final class AddNameHandler extends ActionHandler<String> {
  AddNameHandler(this.deps);

  final Deps deps;

  @override
  Future<Reply> handle(String incoming, RequestContext ctx) async {
    deps.root.handled++;
    final counted = await deps.execute('SELECT count(*) FROM names');
    if (counted case Fail(:final issues)) return Reply.reject(issues);
    final count = counted.valueOrNull!.single.single! as int;
    await deps.root.barrier();
    final added = await deps.execute(
      Sql.named('INSERT INTO names (name) VALUES (@name)'),
      parameters: {'name': '$incoming$count'},
    );
    if (added case Fail(:final issues)) return Reply.reject(issues);
    return const Reply.noContent();
  }
}

App<Root, Deps> appWith(Root root) => App.build<Root, Deps>(
  routes: [
    const Route.of(
      contract.Endpoint<String>(
        name: 'AddName',
        method: HttpMethod.post,
        path: '/names',
        incoming: RequestContract<String>(name: 'IncomingAddName', read: readName, body: .required),
        authentication: .none,
        idempotency: Idempotency.notApplicable(reason: 'a test'),
        responses: {},
      ),
      AddNameHandler.new,
    ),
  ],
  root: root,
  work: PgUnitOfWork<Root, Deps, PgTx>(
    begin: (root, options) => root.pool.begin(options),
    bind: Deps.new,
    commit: (tx) => tx.commit(),
    rollback: (tx) => tx.rollback(),
    retry: const RetryPolicy(backoff: Backoff.none()),
  ),
  workDefaults: const WorkOptions(isolation: .serializable),
  observability: Observability(logs: LogPolicy.json(write: (_) {}, summary: false)),
).valueOrNull!;

RawRequest post(String text) => RawRequest(
  method: HttpMethod.post,
  uri: Uri.parse('/names'),
  headers: Headers.of({'content-type': 'application/json'}),
  body: RequestBody.stream(Stream.value(utf8.encode('{"text":"$text"}'))),
  meta: RequestMeta(requestId: RequestId('req_$text'), source: 'test'),
);

void main() {
  group('on Postgres', skip: skipWithoutRuntime, () {
    late PgContainer container;
    late PgPool pool;

    setUpAll(() async {
      container = await PgContainer.start();
      pool = PgPool.endpoint(container.endpoint, maxConnections: 4, sslMode: .disable);
      await pool.pool.execute('CREATE TABLE names (name text PRIMARY KEY)');
      await pool.pool.execute('CREATE TABLE stock (sku text PRIMARY KEY, count int)');
    });
    tearDownAll(() async {
      await pool.close();
      await container.stop();
    });
    setUp(() async {
      await pool.pool.execute('TRUNCATE names');
      await pool.pool.execute('TRUNCATE stock');
      await pool.pool.execute("INSERT INTO stock VALUES ('a', 1), ('b', 1)");
    });

    Future<PgTx> begin(PgPool pool) async =>
        (await pool.begin(const WorkOptions(isolation: .serializable))).valueOrNull!;

    /// Two serializable transactions that each read what the other writes. Returns the results of the two writes
    /// and the two commits.
    Future<List<Checked<void>>> writeSkew(PgPool pool) async {
      final a = await begin(pool);
      final b = await begin(pool);
      await a.execute('SELECT count(*) FROM names');
      await b.execute('SELECT count(*) FROM names');
      final results = <Checked<void>>[
        await a.execute("INSERT INTO names VALUES ('a')"),
        await b.execute("INSERT INTO names VALUES ('b')"),
      ];
      results
        ..add(await a.commit())
        ..add(await b.commit());
      return results;
    }

    IssueKind? failure(List<Checked<void>> results) => results.whereType<Fail<void>>().firstOrNull?.issues.single.kind;

    test('a serialization failure is a concurrent update', () async {
      final kind = failure(await writeSkew(pool));
      expect(kind, isA<Conflict>().having((c) => c.reason, 'reason', 'concurrent_update'));
      expect(await pool.pool.execute('SELECT name FROM names'), hasLength(1));
    });

    test('a deadlock is a concurrent update', () async {
      final a = (await pool.begin(const WorkOptions())).valueOrNull!;
      final b = (await pool.begin(const WorkOptions())).valueOrNull!;
      await a.execute("UPDATE stock SET count = 0 WHERE sku = 'a'");
      await b.execute("UPDATE stock SET count = 0 WHERE sku = 'b'");
      // Each transaction waits for the lock of the other. Postgres stops one of them after `deadlock_timeout`.
      final results = await Future.wait([
        a.execute("UPDATE stock SET count = 2 WHERE sku = 'b'"),
        b.execute("UPDATE stock SET count = 2 WHERE sku = 'a'"),
      ]);
      final kinds = results.map((result) => result.issuesOrNull?.single.kind);
      expect(kinds.whereType<Conflict>().single.reason, 'concurrent_update');
      await a.rollback();
      await b.rollback();
    });

    test('a pool with no codes for concurrent updates keeps the error of Postgres', () async {
      final strict = PgPool.endpoint(
        container.endpoint,
        maxConnections: 2,
        sslMode: .disable,
        concurrentUpdates: const {},
      );
      final kind = failure(await writeSkew(strict))! as Unexpected;
      expect((kind.error as ServerException).code, PgErrors.serializationFailure);
      await strict.close();
    });

    test('the engine runs a request again after a serialization failure, and both requests commit', () async {
      final root = Root(pool);
      final app = appWith(root);
      final handled = await Future.wait([app.handle(post('x')), app.handle(post('y'))]);
      expect(handled.map((h) => h.response.status), [204, 204]);
      // Under load, the attempt that runs again can meet a second serialization failure. Thus, it has 2 or more attempts.
      final attempts = handled.map((h) => h.trace.attempts).toList()..sort();
      expect(attempts, [1, greaterThanOrEqualTo(2)]);
      expect(root.handled, attempts.reduce((a, b) => a + b));
      final rows = await pool.pool.execute('SELECT name FROM names ORDER BY name');
      final names = rows.map((row) => row.single! as String);
      // The request that ran again counted the name of the other request.
      expect(names.map((name) => name.substring(1)).toList()..sort(), ['0', '1']);
    });

    test('a request that gets no connection in time is 503 with Retry-After', () async {
      final small = PgPool.endpoint(
        container.endpoint,
        maxConnections: 1,
        sslMode: .disable,
        acquireTimeout: const Duration(milliseconds: 100),
      );
      final held = await heldTransaction(small);
      final handled = await appWith(Root(small)).handle(post('z'));
      expect(handled.response.status, 503);
      expect(handled.response.headers.first('Retry-After'), '1');
      expect(handled.trace.attempts, 1);
      await held.rollback();
      await small.close();
    });
  });
}
