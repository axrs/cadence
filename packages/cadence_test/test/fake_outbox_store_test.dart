import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:test/test.dart';

final _start = DateTime.utc(2026, 12, 8, 10);
const _lease = Duration(minutes: 2);
const _grace = Duration(seconds: 30);

/// An envelope of the effect [id], recorded [after] the start.
EffectEnvelope _envelope(String id, {Duration after = Duration.zero, bool eager = false, String? key}) =>
    EffectEnvelope(
      effectId: id,
      type: 'ProductCreated',
      data: {'productId': 'prd_$id'},
      eager: eager,
      requestId: 'req_$id',
      endpoint: 'CreateProduct',
      orderingKey: key,
      recordedAt: _start.add(after),
    );

void main() {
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

  test('append adds pending entries, and refuses an effect id that is already there', () async {
    expect(await outbox.append([_envelope('a'), _envelope('b')]), isPass());
    expect(outbox.pending.map((record) => record.envelope.effectId), ['a', 'b']);
    expect(outbox.log, ['append ProductCreated a', 'append ProductCreated b']);

    expect(await outbox.append([_envelope('c'), _envelope('a')]), isFail(hasIssue(code: 'cadence.conflict')));
    expect(await outbox.append([_envelope('d'), _envelope('d')]), isFail(hasIssue(code: 'cadence.conflict')));
    expect(outbox.records, hasLength(2), reason: 'a refused append adds no entry');
  });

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
    expect(outbox.withStatus(FakeOutboxStatus.claimed), hasLength(3));
  });

  test('when the lease ends, an other relay claims the entry again, with the next attempt', () async {
    await outbox.append([_envelope('a')]);
    expect(await claim(), [('a', 1)]);
    clock.advance(_lease);
    expect(await claim(), [('a', 2)]);
  });

  test('an eager entry waits for eagerGrace before the first claim; an other entry does not wait', () async {
    await outbox.append([_envelope('eager', eager: true), _envelope('plain')]);
    expect(await claim(), [('plain', 1)]);
    clock.advance(_grace - const Duration(seconds: 1));
    expect(await claim(), isEmpty);
    clock.advance(const Duration(seconds: 1));
    expect(await claim(), [('eager', 1)]);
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
    await outbox.retryLater('a1', at: clock.now(), issues: Issues.single(const Unavailable()));
    expect(await claim(), [('a1', 2)], reason: 'a2 waits for a1, also when a1 waits for a retry');
    await outbox.delivered('a1');
    expect(await claim(), [('a2', 1)]);
    await outbox.dead('a2', issues: Issues.single(const NotFound('product')));
    expect(await claim(), [('a3', 1)], reason: 'a dead entry does not stop the next entry');
  });

  test('retryLater makes the entry pending, due at the time, with the issues of the failure', () async {
    await outbox.append([_envelope('a', eager: true)]);
    clock.advance(_grace);
    await claim();
    final failure = Issues.single(const Unavailable());
    expect(await outbox.retryLater('a', at: clock.now().add(const Duration(minutes: 1)), issues: failure), isPass());
    expect(outbox.pending.single.issues, failure);
    expect(await claim(), isEmpty, reason: 'the entry is not due');
    clock.advance(const Duration(minutes: 1));
    final again = (await outbox.claim(limit: 10, lease: _lease, eagerGrace: _grace)).valueOrNull!.single;
    expect((again.attempt, again.issues), (2, failure), reason: 'the eager grace applies only before the first claim');
  });

  test('a delivered entry and a dead entry are not claimed again; a dead entry keeps its issues', () async {
    await outbox.append([_envelope('a'), _envelope('b')]);
    await claim();
    expect(await outbox.delivered('a'), isPass());
    expect(await outbox.dead('b', issues: Issues.single(const NotFound('product'))), isPass());
    clock.advance(_lease);
    expect(await claim(), isEmpty);
    expect(outbox.withStatus(FakeOutboxStatus.delivered).single.envelope.effectId, 'a');
    expect(outbox.withStatus(FakeOutboxStatus.dead).single.issues, isNotNull);
    expect(outbox.log.skip(2), ['claim 2', 'delivered a', 'dead b', 'claim 0']);
  });

  test('delivered, retryLater and dead give NotFound for an effect id that is not there', () async {
    expect(await outbox.delivered('x'), isFail(hasIssue(code: 'cadence.not_found')));
    expect(
      await outbox.retryLater('x', at: _start, issues: Issues.single(const Unavailable())),
      isFail(hasIssue(code: 'cadence.not_found')),
    );
    expect(
      await outbox.dead('x', issues: Issues.single(const Unavailable())),
      isFail(hasIssue(code: 'cadence.not_found')),
    );
  });

  test('failNext makes the next call fail, and the call does not change the store', () async {
    outbox.failNext(Issues.single(const Unavailable()));
    expect(await outbox.append([_envelope('a')]), isFail(hasIssue(code: 'cadence.unavailable')));
    expect(outbox.records, isEmpty);
    expect(await outbox.append([_envelope('a')]), isPass());
  });
}
