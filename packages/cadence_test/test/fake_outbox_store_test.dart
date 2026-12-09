import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:test/test.dart';

final _start = DateTime.utc(2026, 12, 8, 10);
const _lease = Duration(minutes: 2);
const _grace = Duration(seconds: 30);

/// An envelope of the effect [id], recorded [after] the start.
EffectEnvelope _envelope(String id, {Duration after = .zero, bool eager = false, String? key}) => EffectEnvelope(
  effectId: EffectId(id),
  type: 'ProductCreated',
  data: {'productId': 'prd_$id'},
  eager: eager,
  requestId: RequestId('req_$id'),
  endpoint: 'CreateProduct',
  orderingKey: key,
  recordedAt: _start.add(after),
);

void main() {
  runOutboxStoreConformance('FakeOutboxStore', () async => FakeOutboxStoreUnderTest());

  late MkClock clock;
  late FakeOutboxStore outbox;

  setUp(() {
    clock = MkClock(_start);
    outbox = FakeOutboxStore(clock: clock);
  });

  Future<List<(String, int)>> claim({int limit = 10}) async {
    final claimed = (await outbox.claim(limit: limit, lease: _lease, eagerGrace: _grace)).valueOrNull!;
    return [for (final entry in claimed) (entry.envelope.effectId, entry.attempt)];
  }

  test('append adds pending entries', () async {
    expect(await outbox.append([_envelope('a'), _envelope('b')]), isPass());
    expect(outbox.pending.map((record) => record.envelope.effectId), ['a', 'b']);
    expect(outbox.log, ['append ProductCreated a', 'append ProductCreated b']);
  });

  for (final (name, ids) in [
    ('an effect id that is already there', ['c', 'a']),
    ('an effect id two times in one call', ['d', 'd']),
  ]) {
    test('append refuses $name, and adds no entry', () async {
      await outbox.append([_envelope('a'), _envelope('b')]);
      expect(await outbox.append(ids.map(_envelope).toList()), isFail(hasIssue(code: 'cadence.conflict')));
      expect(outbox.records, hasLength(2));
    });
  }

  test('claim gives the entries in the sequence of their record time, with a maximum of limit', () async {
    await outbox.append([
      _envelope('b', after: const Duration(seconds: 2)),
      _envelope('a', after: const Duration(seconds: 1)),
      _envelope('c', after: const Duration(seconds: 3)),
    ]);
    clock.advance(const Duration(seconds: 3));
    expect(await claim(limit: 2), [('a', 1), ('b', 1)]);
    expect(await claim(), [('c', 1)], reason: 'a claimed entry is not claimed again during its lease');
    expect(await claim(), isEmpty);
    expect(outbox.withStatus(.claimed), hasLength(3));
  });

  test('claim gives one entry of a key at a time, until the earlier entry is delivered or dead', () async {
    await outbox.append([
      _envelope('a1', key: 'a'),
      _envelope('a2', key: 'a', after: const Duration(seconds: 1)),
      _envelope('a3', key: 'a', after: const Duration(seconds: 2)),
      _envelope('b1', key: 'b', after: const Duration(seconds: 3)),
    ]);
    clock.advance(const Duration(seconds: 3));
    expect(await claim(), [('a1', 1), ('b1', 1)]);
    await outbox.retryLater(const EffectId('a1'), at: clock.now(), issues: Issues.single(const Unavailable()));
    expect(await claim(), [('a1', 2)], reason: 'a2 waits for a1, also when a1 waits for a retry');
    await outbox.delivered(const EffectId('a1'));
    expect(await claim(), [('a2', 1)]);
    await outbox.dead(const EffectId('a2'), issues: Issues.single(const NotFound('product')));
    expect(await claim(), [('a3', 1)], reason: 'a dead entry does not stop the next entry');
  });

  test('retryLater makes the entry pending, due at the time, with the issues of the failure', () async {
    await outbox.append([_envelope('a', eager: true)]);
    clock.advance(_grace);
    await claim();
    final failure = Issues.single(const Unavailable());
    expect(
      await outbox.retryLater(const EffectId('a'), at: clock.now().add(const Duration(minutes: 1)), issues: failure),
      isPass(),
    );
    expect(outbox.pending.single.issues, failure);
    expect(await claim(), isEmpty, reason: 'the entry is not due');
    clock.advance(const Duration(minutes: 1));
    final again = (await outbox.claim(limit: 10, lease: _lease, eagerGrace: _grace)).valueOrNull!.single;
    expect((again.attempt, again.issues), (2, failure), reason: 'the eager grace applies only before the first claim');
  });

  group('a delivered entry and a dead entry', () {
    setUp(() async {
      await outbox.append([_envelope('a'), _envelope('b')]);
      await claim();
      expect(await outbox.delivered(const EffectId('a')), isPass());
      expect(await outbox.dead(const EffectId('b'), issues: Issues.single(const NotFound('product'))), isPass());
      clock.advance(_lease);
    });

    test('are not claimed again', () async {
      expect(await claim(), isEmpty);
      expect(outbox.log.skip(2), ['claim 2', 'delivered a', 'dead b', 'claim 0']);
    });

    test('keep their status, and a dead entry keeps its issues', () {
      expect(outbox.withStatus(.delivered).single.envelope.effectId, 'a');
      expect(outbox.withStatus(.dead).single.issues, isNotNull);
    });
  });

  test('failNext makes the next call fail, and the call does not change the store', () async {
    outbox.failNext(Issues.single(const Unavailable()));
    expect(await outbox.append([_envelope('a')]), isFail(hasIssue(code: 'cadence.unavailable')));
    expect(outbox.records, isEmpty);
    expect(await outbox.append([_envelope('a')]), isPass());
  });
}
