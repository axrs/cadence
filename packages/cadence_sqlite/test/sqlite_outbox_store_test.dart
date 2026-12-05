import 'dart:io';

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_sqlite/cadence_sqlite.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:test/test.dart';

/// A [SqliteOutboxStore] where each call runs in a transaction of its own, and commits.
///
/// A relay does not keep its transaction open: in one process, the committed lease of a claim stops an other relay.
/// Thus [relay] gives a store of the same kind, and two relays that claim at the same time wait in the write queue.
final class SqliteOutboxStoreUnderTest implements OutboxStoreUnderTest, OutboxStore {
  SqliteOutboxStoreUnderTest(this._db);

  final SqliteDatabase _db;
  final _clock = MkClock(DateTime.utc(2026, 12, 6, 12));

  /// Runs [body] in a new transaction that writes. If [body] passes and [commit] is true, commits the transaction.
  Future<Checked<T>> _in<T>(Future<Checked<T>> Function(SqliteOutboxStore inner) body, {bool commit = true}) async {
    final tx = (await SqliteTx.begin(
      _db,
      const WorkOptions(readOnly: false),
      queueTimeout: const Duration(seconds: 5),
    )).valueOrNull!;
    final result = await body(SqliteOutboxStore(tx, clock: _clock));
    if (commit && result is Pass<T>) {
      if (await tx.commit() case Fail(:final issues)) return Fail(issues);
    } else {
      await tx.rollback();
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
      _in((inner) => inner.append(envelopes), commit: commit);

  @override
  Future<OutboxStore> relay() async => this;

  @override
  Future<void> close() => .value();

  @override
  Future<Checked<void>> append(List<EffectEnvelope> envelopes) => _in((inner) => inner.append(envelopes));

  @override
  Future<Checked<List<OutboxEntry>>> claim({
    required int limit,
    required Duration lease,
    required Duration eagerGrace,
  }) => _in((inner) => inner.claim(limit: limit, lease: lease, eagerGrace: eagerGrace));

  @override
  Future<Checked<void>> delivered(String effectId, {int? attempt}) =>
      _in((inner) => inner.delivered(EffectId(effectId), attempt: attempt));

  @override
  Future<Checked<void>> retryLater(String effectId, {required DateTime at, required Issues issues, int? attempt}) =>
      _in((inner) => inner.retryLater(EffectId(effectId), at: at, issues: issues, attempt: attempt));

  @override
  Future<Checked<void>> dead(String effectId, {required Issues issues, int? attempt}) =>
      _in((inner) => inner.dead(EffectId(effectId), issues: issues, attempt: attempt));
}

void main() {
  late Directory dir;
  late SqliteDatabase db;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('cadence_sqlite_outbox_');
    db = (await SqliteDatabase.open('${dir.path}/app.db')).valueOrNull!;
    await db.writer.script(File('lib/sql/sqlite/cadence_outbox.sql').readAsStringSync());
  });

  tearDown(() async {
    await db.close();
    await dir.delete(recursive: true);
  });

  runOutboxStoreConformance('SqliteOutboxStore', () async => SqliteOutboxStoreUnderTest(db));

  test('a record time keeps its microseconds, and the issues of an attempt come back', () async {
    final outbox = SqliteOutboxStoreUnderTest(db);
    final at = DateTime.utc(2026, 12, 6, 11, 59, 59, 123, 456);
    final appended = await outbox.append([
      EffectEnvelope(
        effectId: const EffectId('eff_1'),
        type: 'NoteAdded',
        data: const {'id': 'nte_1'},
        requestId: const RequestId('req_1'),
        eager: false,
        endpoint: 'AddNote',
        recordedAt: at,
      ),
    ]);
    expect(appended.isPass, isTrue);
    const lease = Duration(minutes: 1);
    final first = (await outbox.claim(limit: 1, lease: lease, eagerGrace: .zero)).valueOrNull!;
    expect(first.map((entry) => entry.envelope.recordedAt), [at]);
    final now = outbox.now;
    await outbox.retryLater(
      'eff_1',
      at: now,
      issues: Issues.single(const NotFound('note', id: 'nte_1')),
    );
    final second = (await outbox.claim(limit: 2, lease: lease, eagerGrace: .zero)).valueOrNull!;
    expect(second.map((entry) => (entry.attempt, entry.issues?.firstOrNull?.code)), [(2, 'cadence.not_found')]);
  });

  test('reads the issues of a row in the stored form of an earlier version', () async {
    final outbox = SqliteOutboxStoreUnderTest(db);
    final recorded = EffectEnvelope(
      effectId: const EffectId('eff_1'),
      type: 'NoteAdded',
      data: const {'id': 'nte_1'},
      requestId: const RequestId('req_1'),
      eager: false,
      endpoint: 'AddNote',
      recordedAt: outbox.now,
    );
    expect((await outbox.append([recorded])).isPass, isTrue);
    const lease = Duration(minutes: 1);
    await outbox.claim(limit: 1, lease: lease, eagerGrace: .zero);
    final now = outbox.now;
    await outbox.retryLater(
      'eff_1',
      at: now,
      issues: Issues.single(const NotFound('note', id: 'nte_1')),
    );
    final tx = (await SqliteTx.begin(
      db,
      const WorkOptions(readOnly: false),
      queueTimeout: const Duration(seconds: 5),
    )).valueOrNull!;
    expect(
      (await tx.execute(
        'UPDATE cadence_outbox SET issues = ?1 WHERE effect_id = ?2',
        parameters: [storedForm, 'eff_1'],
      )).isPass,
      isTrue,
    );
    expect((await tx.commit()).isPass, isTrue);
    final issues = (await outbox.claim(limit: 1, lease: lease, eagerGrace: .zero)).valueOrNull!.single.issues!;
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
}

/// The issues of a failed attempt, as a store of version 0.2.1 wrote them.
const storedForm =
    '[{"code":"cadence.not_found","status":404,"params":{"resource":"note","id":"nte_1"},"internal":false},{"code":"cadence.unexpected","status":500,"params":{},"internal":true}]';
