@Timeout(Duration(minutes: 3))
library;

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart' hide Endpoint;
import 'package:cadence_sql/cadence_sql.dart';
import 'package:cadence_sql/testing.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:postgres/postgres.dart' show Sql;
import 'package:test/test.dart';

import 'support/sql_files.dart';

final start = DateTime.utc(2026, 12, 8, 9);
const lease = Duration(minutes: 2);
const grace = Duration(seconds: 30);

EffectEnvelope envelope(String id) => EffectEnvelope(
  effectId: EffectId(id),
  type: 'ProductCreated',
  data: {'id': 'prd_$id'},
  eager: false,
  requestId: RequestId('req_$id'),
  endpoint: 'CreateProduct',
  recordedAt: start,
);

/// A [PgOutboxStore] on a pool. Each call of [store] runs in its own transaction, and the transaction commits.
final class PgOutboxStoreUnderTest implements OutboxStoreUnderTest, OutboxStore {
  PgOutboxStoreUnderTest(this._pool);

  final PgPool _pool;
  final _clock = MkClock(start);
  final _open = <PgTx>[];

  Future<PgOutboxStore> _begin() async {
    final tx = (await _pool.begin(const WorkOptions())).valueOrNull!;
    _open.add(tx);
    return PgOutboxStore(tx, clock: _clock);
  }

  /// Runs [body] in a new transaction. If [body] passes and [commit] is true, commits the transaction.
  Future<Checked<T>> _in<T>(Future<Checked<T>> Function(PgOutboxStore store) body, {bool commit = true}) async {
    final store = await _begin();
    final result = await body(store);
    if (commit && result is Pass<T>) {
      if (await store.tx.commit() case Fail(:final issues)) return Fail(issues);
    } else {
      await store.tx.rollback();
    }
    return result;
  }

  @override
  OutboxStore get store => this;

  @override
  DateTime get now => _clock.now();

  @override
  void advance(Duration duration) => _clock.advance(duration);

  @override
  Future<Checked<void>> appendInWork(List<EffectEnvelope> envelopes, {required bool commit}) =>
      _in((store) => store.append(envelopes), commit: commit);

  @override
  Future<OutboxStore> relay() => _begin();

  // Roll back each transaction that a test left open. Else the next `TRUNCATE` waits for its locks.
  @override
  Future<void> close() async {
    for (final tx in _open) {
      if (!tx.closed) await tx.rollback();
    }
  }

  @override
  Future<Checked<void>> append(List<EffectEnvelope> envelopes) => _in((store) => store.append(envelopes));

  @override
  Future<Checked<List<OutboxEntry>>> claim({
    required int limit,
    required Duration lease,
    required Duration eagerGrace,
  }) => _in((store) => store.claim(limit: limit, lease: lease, eagerGrace: eagerGrace));

  @override
  Future<Checked<void>> delivered(String effectId, {int? attempt}) =>
      _in((store) => store.delivered(EffectId(effectId), attempt: attempt));

  @override
  Future<Checked<void>> retryLater(String effectId, {required DateTime at, required Issues issues, int? attempt}) =>
      _in((store) => store.retryLater(EffectId(effectId), at: at, issues: issues, attempt: attempt));

  @override
  Future<Checked<void>> dead(String effectId, {required Issues issues, int? attempt}) =>
      _in((store) => store.dead(EffectId(effectId), issues: issues, attempt: attempt));
}

void main() {
  group('on Postgres', skip: skipWithoutRuntime, () {
    late PgContainer container;
    late PgPool pool;

    setUpAll(() async {
      container = await PgContainer.start();
      pool = PgPool.endpoint(container.endpoint, maxConnections: 4, sslMode: .disable);
      await applySqlFiles(pool, ['cadence_outbox.sql']);
    });
    tearDownAll(() async {
      await pool.close();
      await container.stop();
    });
    setUp(() => pool.pool.execute('TRUNCATE cadence_outbox'));

    // The suite reads the `traceparent` of each entry. Thus it also checks that the file makes this column.
    runOutboxStoreConformance('PgOutboxStore', () async => PgOutboxStoreUnderTest(pool));

    test('a dead entry and an entry to retry keep their issues as stored issues', () async {
      final underTest = PgOutboxStoreUnderTest(pool);
      addTearDown(underTest.close);
      expect(await underTest.append([envelope('a'), envelope('b')]), isPass());
      await underTest.claim(limit: 10, lease: lease, eagerGrace: grace);
      final issues = Issues.single(const NotFound('product', id: 'prd_a'));
      expect(await underTest.retryLater('a', at: start, issues: issues), isPass());
      expect(await underTest.dead('b', issues: Issues.single(Unexpected(StateError('no route')))), isPass());
      final entry = (await underTest.claim(limit: 10, lease: lease, eagerGrace: grace)).valueOrNull!.single;
      expect(entry.issues!.single.kind, isA<StoredIssue>());
      final rows = await pool.pool.execute("SELECT status, issues FROM cadence_outbox WHERE effect_id = 'b'");
      final [status, json] = rows.single;
      expect(status, 'dead');
      expect(StoredIssue.fromJson(json)!.single.visibility, Visibility.internal);
    });

    test('reads the issues of a row in the stored form of an earlier version', () async {
      final underTest = PgOutboxStoreUnderTest(pool);
      addTearDown(underTest.close);
      expect(await underTest.append([envelope('a')]), isPass());
      await underTest.claim(limit: 10, lease: lease, eagerGrace: grace);
      expect(
        await underTest.retryLater(
          'a',
          at: start,
          issues: Issues.single(const NotFound('note', id: 'nte_1')),
        ),
        isPass(),
      );
      await pool.pool.execute(
        Sql.named("UPDATE cadence_outbox SET issues = CAST(@issues AS jsonb) WHERE effect_id = 'a'"),
        parameters: {'issues': storedForm},
      );
      final issues = (await underTest.claim(limit: 10, lease: lease, eagerGrace: grace)).valueOrNull!.single.issues!;
      expect(
        [
          for (final issue in issues) [issue.code, issue.kind.status, issue.params, issue.visibility],
        ],
        [
          [
            'cadence.not_found',
            404,
            {'resource': 'note', 'id': 'nte_1'},
            Visibility.public,
          ],
          ['cadence.unexpected', 500, <String, Object?>{}, Visibility.internal],
        ],
      );
    });

    test('a closed work refuses each call', () async {
      final unit = PgUnitOfWork<PgPool, PgOutboxStore, PgTx>(
        begin: (pool, options) => pool.begin(options),
        bind: (pool, tx, work) => PgOutboxStore(tx, work: work),
        commit: (tx) => tx.commit(),
        rollback: (tx) => tx.rollback(),
      );
      final work = (await unit.begin(pool, requestId: 'req_1')).valueOrNull!;
      await work.commit();
      final store = work.deps;
      expect((await store.append([envelope('a')])).issuesOrNull!.single.kind, isA<WorkClosed>());
      expect((await store.claim(limit: 1, lease: lease, eagerGrace: grace)).isPass, isFalse);
      expect((await store.delivered(const EffectId('a'))).issuesOrNull!.single.kind, isA<WorkClosed>());
    });
  });
}

/// The issues of a failed attempt, as a store of version 0.4.1 wrote them.
const storedForm =
    '[{"code":"cadence.not_found","status":404,"params":{"resource":"note","id":"nte_1"},"internal":false},{"code":"cadence.unexpected","status":500,"params":{},"internal":true}]';
