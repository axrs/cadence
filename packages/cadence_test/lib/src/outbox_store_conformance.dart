/// The conformance suite of the outbox stores.
library;

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:matcher/expect.dart';
import 'package:test_api/scaffolding.dart' show group, test, setUp, tearDown;

import 'fake_outbox_store.dart';
import 'mk_clock.dart';

part 'outbox_suite.dart';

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
  ///
  /// If the append fails, gives its `Fail`.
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
