/// The conformance suite of the outbox stores.
library;

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:matcher/expect.dart';
import 'package:test_api/scaffolding.dart' show group, test, setUp, tearDown;

import 'fake_outbox_store.dart';
import 'mk_clock.dart';

/// A store in a conformance test, with control of its time and of the unit of work of a request.
abstract interface class OutboxStoreUnderTest {
  /// The store of a relay. Each call has an immediate effect: the call commits its change.
  ///
  /// Each test gets a new, empty store.
  OutboxStore get store;

  /// The time of the store now. The suite makes the record times of the entries from it.
  DateTime get now;

  /// Moves the time of the store forward by [duration], so that an entry becomes due or a lease ends.
  void advance(Duration duration);

  /// Appends the [envelopes] in the unit of work of a request.
  ///
  /// If [commit] is true and the append passes, the work commits. Else the work rolls back.
  /// Returns the result of the append.
  Future<Checked<void>> appendInWork(List<EffectEnvelope> envelopes, {required bool commit});

  /// Makes the store of another relay, which works at the same time as [store].
  ///
  /// The store of a transaction stays open until [close]. Thus its claims hold their locks.
  Future<OutboxStore> relay();

  /// Removes the data of the store after the test.
  Future<void> close();
}

/// Runs the conformance suite on a store that [build] makes. The suite calls [build] one time for each test.
///
/// Each store must pass the suite. The suite checks the rules of `OutboxStore`:
///
/// - A claim gives the due entries in the sequence of their record time, to a limit, with each field of the envelope.
/// - A claim holds an entry for its lease. After the lease, another claim gets the entry with the next attempt.
/// - An eager entry waits for the eager grace before its first claim.
/// - An `orderingKey` gives one entry at a time, until the earlier entry is delivered or dead.
/// - `retryLater` makes the entry due later, with the issues of the attempt.
/// - A delivered entry and a dead entry are not claimed again.
/// - `delivered`, `retryLater` and `dead` give `NotFound` for an entry that is not there.
/// - A second entry with the same effect id is `OutboxStore.duplicateEffect`.
/// - A rollback of the request removes its entries.
/// - Two relays claim different entries.
///
/// A store can keep the Data of an envelope as JSON. Then a timestamp and a decimal come back as text.
///
/// ```dart
/// runOutboxStoreConformance('FakeOutboxStore', () async => FakeOutboxStoreUnderTest());
/// ```
void runOutboxStoreConformance(String name, Future<OutboxStoreUnderTest> Function() build) {
  group('$name outbox store conformance', () {
    late OutboxStoreUnderTest underTest;
    late DateTime start;

    setUp(() async {
      underTest = await build();
      start = underTest.now;
    });
    tearDown(() => underTest.close());

    final suite = _OutboxSuite(() => underTest, () => start);
    _claimTests(suite);
    _finishTests(suite);
    _appendTests(suite);
  });
}

/// The tests of the claims: the sequence, the leases, the limit, the eager grace and the ordering keys.
void _claimTests(_OutboxSuite suite) {
  test(
    'a claim gives the entries in the sequence of their record time, with their envelope',
    () => suite.claimGivesSequenceAndEnvelope(),
  );
  test(
    'a claimed entry waits for the end of its lease, and the next claim adds an attempt',
    () => suite.claimWaitsForLease(),
  );
  test('the limit and the time of a due entry hold', () => suite.limitAndDueTimeHold());
  test(
    'an eager entry waits for its grace before the first claim, and another entry does not wait',
    () => suite.eagerEntryWaitsForGrace(),
  );
  test(
    'an ordering key keeps its sequence until the earlier entry is delivered or dead',
    () => suite.orderingKeyKeepsSequence(),
  );
}

/// The tests of `retryLater`, `delivered` and `dead`.
void _finishTests(_OutboxSuite suite) {
  test(
    'retryLater makes the entry due later, with the issues of the attempt',
    () => suite.retryLaterMakesEntryDueLater(),
  );
  test('a delivered entry and a dead entry are not claimed again', () => suite.deliveredAndDeadAreNotClaimed());
  test('a relay whose lease went to another relay cannot change the entry', () => suite.lostLeaseCannotChangeEntry());
  test('an unknown entry is NotFound', () => suite.unknownEntryIsNotFound());
}

/// The tests of the appends and of two relays.
void _appendTests(_OutboxSuite suite) {
  test('a second entry with the same effect id is a Conflict', () => suite.sameEffectIdIsConflict());
  test('a rollback of the request removes its entries, and a relay can append', () => suite.rollbackRemovesEntries());
  test(
    'two relays, one after the other, claim different entries, and do not wait for each other',
    () => suite.relaysOneAfterOtherClaimDifferentEntries(),
  );
  test('two relays at the same time claim each entry one time', () => suite.relaysAtSameTimeClaimOneTime());
}

/// The lease of each claim in the suite.
const _lease = Duration(minutes: 2);

/// The grace of an eager entry in the suite.
const _grace = Duration(seconds: 30);

/// The `traceparent` of each envelope in the suite.
const _traceparent = '00-4bf92f3577b34da6a3ce929d0e0e4736-00f067aa0ba902b7-01';

/// The steps and the tests of [runOutboxStoreConformance]. Each test gets the store of the current test.
final class _OutboxSuite {
  _OutboxSuite(this._underTest, this._start);

  final OutboxStoreUnderTest Function() _underTest;
  final DateTime Function() _start;

  /// The store and its clock of the current test.
  OutboxStoreUnderTest get underTest => _underTest();

  /// The time of the store at the start of the current test.
  DateTime get start => _start();

  /// Gives an envelope with the effect [id], recorded [after] the start.
  EffectEnvelope envelope(String id, {Duration after = .zero, bool eager = false, String? orderingKey}) => .new(
    effectId: EffectId(id),
    type: 'ProductCreated',
    data: {
      'id': 'prd_$id',
      'at': DataTimestamp(start),
      'price': DataDecimal.parse('19.90').valueOrNull,
      'lines': [1, 2.5, true, null, 'text'],
    },
    eager: eager,
    requestId: RequestId('req_$id'),
    endpoint: 'CreateProduct',
    recordedAt: start.add(after),
    orderingKey: orderingKey,
    traceId: 'trace_$id',
    traceparent: _traceparent,
    subject: 'usr_1',
    version: '1',
  );

  /// Appends the [envelopes] in a unit of work that commits, and expects a `Pass`.
  Future<void> append(List<EffectEnvelope> envelopes) async =>
      expect(await underTest.appendInWork(envelopes, commit: true), isA<Pass<void>>());

  /// Claims the due entries to the [limit], with the store of the relay [by] or the store of the test.
  Future<List<OutboxEntry>> claim({int limit = 10, OutboxStore? by}) async =>
      switch (await (by ?? underTest.store).claim(limit: limit, lease: _lease, eagerGrace: _grace)) {
        Pass(:final value) => value,
        Fail(:final issues) => fail('claim failed: $issues'),
      };

  /// Claims the due entries to the [limit], and gives the effect id and the attempt of each, as `id#attempt`.
  Future<List<String>> claimIds({int limit = 10}) async => [
    for (final entry in await claim(limit: limit)) '${entry.envelope.effectId}#${entry.attempt}',
  ];

  /// Expects that the [call] gives a `Pass`.
  Future<void> passes(Future<Checked<void>> call) async => expect(await call, isA<Pass<void>>());

  /// Gives a matcher of a `Fail` with one issue of the [kind].
  Matcher failsWith(Matcher kind) =>
      isA<Fail<void>>().having((result) => result.issues.single.kind, 'the kind of the issue', kind);

  /// The test: a claim gives the entries in the sequence of their record time, with their envelope.
  Future<void> claimGivesSequenceAndEnvelope() async {
    final original = envelope('a', after: const Duration(seconds: 1));
    await append([envelope('b', after: const Duration(seconds: 2)), original]);
    underTest.advance(const Duration(seconds: 5));
    final entries = await claim();
    expect([for (final entry in entries) entry.envelope.effectId], ['a', 'b']);
    final first = entries.first;
    expect((first.attempt, first.issues), (1, null));
    _expectSameEnvelope(first.envelope, original);
  }

  /// Expects that the [stored] envelope has each field of the [original] envelope with the effect id `a`.
  void _expectSameEnvelope(EffectEnvelope stored, EffectEnvelope original) {
    expect(stored.recordedAt.isAtSameMomentAs(original.recordedAt), isTrue, reason: '${stored.recordedAt}');
    expect(
      (stored.type, stored.eager, stored.requestId, stored.endpoint, stored.orderingKey),
      ('ProductCreated', false, 'req_a', 'CreateProduct', null),
    );
    expect(
      (stored.subject, stored.version, stored.traceId, stored.traceparent),
      ('usr_1', '1', 'trace_a', _traceparent),
    );
    expect(
      Data.equals(stored.data, original.data) || Data.equals(stored.data, _json(original.data)),
      isTrue,
      reason: 'the Data is ${Data.debug(stored.data)}',
    );
  }

  /// The test: a claimed entry waits for the end of its lease, and the next claim adds an attempt.
  Future<void> claimWaitsForLease() async {
    await append([envelope('a')]);
    expect(await claimIds(), ['a#1']);
    expect(await claimIds(), isEmpty);
    underTest.advance(_lease);
    expect(await claimIds(), ['a#2']);
  }

  /// The test: the limit and the time of a due entry hold.
  Future<void> limitAndDueTimeHold() async {
    underTest.advance(const Duration(seconds: 5));
    await append([envelope('a'), envelope('b', after: const Duration(seconds: 1)), envelope('c', after: _lease)]);
    expect(await claimIds(limit: 1), ['a#1']);
    expect(await claimIds(), ['b#1']);
    underTest.advance(_lease);
    expect(await claimIds(), ['a#2', 'b#2', 'c#1']);
  }

  /// The test: an eager entry waits for its grace before the first claim, and another entry does not wait.
  Future<void> eagerEntryWaitsForGrace() async {
    await append([envelope('a', eager: true), envelope('b', after: const Duration(milliseconds: 1))]);
    underTest.advance(const Duration(milliseconds: 1));
    expect(await claimIds(), ['b#1']);
    underTest.advance(_grace - const Duration(seconds: 1));
    expect(await claimIds(), isEmpty);
    underTest.advance(const Duration(seconds: 1));
    expect(await claimIds(), ['a#1']);
  }

  /// The test: an ordering key keeps its sequence until the earlier entry is delivered or dead.
  Future<void> orderingKeyKeepsSequence() async {
    await append([
      envelope('a1', orderingKey: 'prd_1'),
      envelope('a2', after: const Duration(seconds: 1), orderingKey: 'prd_1'),
      envelope('a3', after: const Duration(seconds: 2), orderingKey: 'prd_1'),
      envelope('b1', after: const Duration(seconds: 3), orderingKey: 'prd_2'),
    ]);
    underTest.advance(const Duration(seconds: 5));
    expect(await claimIds(), ['a1#1', 'b1#1']);
    await passes(underTest.store.delivered(const EffectId('a1')));
    expect(await claimIds(), ['a2#1']);
    await passes(underTest.store.dead(const EffectId('a2'), issues: Issues.single(const UpstreamFailed('payments'))));
    expect(await claimIds(), ['a3#1']);
  }

  /// The test: retryLater makes the entry due later, with the issues of the attempt.
  Future<void> retryLaterMakesEntryDueLater() async {
    await append([envelope('a')]);
    await claimIds();
    final issues = Issues.single(const NotFound('product', id: 'prd_a'));
    await passes(
      underTest.store.retryLater(const EffectId('a'), at: start.add(const Duration(minutes: 5)), issues: issues),
    );
    underTest.advance(const Duration(minutes: 4));
    expect(await claimIds(), isEmpty);
    underTest.advance(const Duration(minutes: 1));
    final entry = (await claim()).single;
    expect(entry.attempt, 2);
    final stored = entry.issues!.single;
    expect((stored.code, stored.kind.status), ('cadence.not_found', 404));
    expect(stored.params, issues.single.params);
  }

  /// The test: a delivered entry and a dead entry are not claimed again.
  Future<void> deliveredAndDeadAreNotClaimed() async {
    await append([envelope('a'), envelope('b')]);
    await claimIds();
    await passes(underTest.store.delivered(const EffectId('a')));
    await passes(underTest.store.dead(const EffectId('b'), issues: Issues.single(Unexpected(StateError('no route')))));
    underTest.advance(_lease);
    expect(await claimIds(), isEmpty);
  }

  /// The test: a relay whose lease went to another relay cannot change the entry.
  Future<void> lostLeaseCannotChangeEntry() async {
    await append([envelope('a')]);
    expect(await claimIds(), ['a#1']);
    underTest.advance(_lease);
    expect(await claimIds(), ['a#2']);
    final issues = Issues.single(const UpstreamFailed('payments'));
    final lost = failsWith(equals(OutboxStore.claimLost));
    expect(await underTest.store.delivered(const EffectId('a'), attempt: 1), lost);
    expect(await underTest.store.retryLater(const EffectId('a'), at: start, issues: issues, attempt: 1), lost);
    expect(await underTest.store.dead(const EffectId('a'), issues: issues, attempt: 1), lost);
    await passes(underTest.store.delivered(const EffectId('a'), attempt: 2));
    expect(
      await underTest.store.retryLater(const EffectId('a'), at: start, issues: issues, attempt: 2),
      lost,
      reason: 'a delivered entry is not claimed',
    );
    underTest.advance(_lease * 2);
    expect(await claimIds(), isEmpty, reason: 'the late relay did not change the delivered entry');
  }

  /// The test: an unknown entry is NotFound.
  Future<void> unknownEntryIsNotFound() async {
    final issues = Issues.single(const UpstreamFailed('payments'));
    final notFound = failsWith(isA<NotFound>());
    expect(await underTest.store.delivered(const EffectId('none')), notFound);
    expect(await underTest.store.retryLater(const EffectId('none'), at: start, issues: issues), notFound);
    expect(await underTest.store.dead(const EffectId('none'), issues: issues), notFound);
  }

  /// The test: a second entry with the same effect id is a Conflict.
  Future<void> sameEffectIdIsConflict() async {
    await append([envelope('a')]);
    final duplicate = failsWith(isA<Conflict>().having((kind) => kind.reason, 'reason', 'duplicate_effect'));
    expect(await underTest.appendInWork([envelope('a')], commit: true), duplicate);
    expect(await underTest.appendInWork([envelope('b'), envelope('b')], commit: true), duplicate);
    expect(await underTest.store.append([envelope('a')]), duplicate);
    expect(await claimIds(), ['a#1'], reason: 'a refused append adds no entry');
  }

  /// The test: a rollback of the request removes its entries, and a relay can append.
  Future<void> rollbackRemovesEntries() async {
    expect(await underTest.appendInWork([envelope('a')], commit: false), isA<Pass<void>>());
    expect(await claimIds(), isEmpty);
    await passes(underTest.store.append([envelope('b')]));
    expect(await claimIds(), ['b#1']);
  }

  /// The test: two relays, one after the other, claim different entries, and do not wait for each other.
  Future<void> relaysOneAfterOtherClaimDifferentEntries() async {
    await append([
      for (final id in ['a', 'b', 'c', 'd']) envelope(id),
    ]);
    final first = await underTest.relay();
    // The check claims a second time.
    // ignore: avoid-duplicate-initializers
    final second = await underTest.relay();
    expect([for (final entry in await claim(limit: 2, by: first)) entry.envelope.effectId], ['a', 'b']);
    expect([for (final entry in await claim(by: second)) entry.envelope.effectId], ['c', 'd']);
  }

  /// The test: two relays at the same time claim each entry one time.
  Future<void> relaysAtSameTimeClaimOneTime() async {
    await append([
      for (final id in ['a', 'b', 'c', 'd']) envelope(id),
    ]);
    final relays = [await underTest.relay(), await underTest.relay()];
    final both = await Future.wait([for (final relay in relays) claim(by: relay)]);
    final ids = [
      for (final entries in both)
        for (final entry in entries) entry.envelope.effectId,
    ];
    expect(ids..sort(), ['a', 'b', 'c', 'd']);
  }
}

/// The JSON form of the Data [value], as a store that keeps the Data as JSON gives it.
Object? _json(Object? value) => switch (StoredData.toJson(value)) {
  Pass(:final value) => value,
  Fail() => fail('the value is not Data: ${Data.debug(value)}'),
};

/// A [FakeOutboxStore] with an [MkClock], for [runOutboxStoreConformance].
///
/// The fake has no transaction. An append with no commit does not go to the store, but the suite gets its result.
final class FakeOutboxStoreUnderTest implements OutboxStoreUnderTest {
  /// Makes a new, empty store.
  FakeOutboxStoreUnderTest() : this._(MkClock(DateTime.utc(2026, 12, 8, 9)));

  FakeOutboxStoreUnderTest._(this._clock) : store = FakeOutboxStore(clock: _clock);

  final MkClock _clock;

  @override
  final FakeOutboxStore store;

  @override
  DateTime get now => _clock.now();

  @override
  void advance(Duration duration) => _clock.advance(duration);

  @override
  Future<Checked<void>> appendInWork(List<EffectEnvelope> envelopes, {required bool commit}) async {
    if (commit) return store.append(envelopes);
    // Check the envelopes against a copy, so that the rolled-back entries do not stay.
    final copy = FakeOutboxStore(clock: _clock);
    final kept = [for (final record in store.records) record.envelope];
    if (kept.isNotEmpty) await copy.append(kept);
    return copy.append(envelopes);
  }

  @override
  Future<OutboxStore> relay() async => store;

  @override
  Future<void> close() async {}
}
