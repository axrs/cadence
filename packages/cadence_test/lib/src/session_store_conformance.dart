/// The conformance suite of the session stores.
library;

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:matcher/expect.dart';
import 'package:test_api/scaffolding.dart' show group, test, setUp, tearDown;

/// A session store in a conformance test.
abstract interface class SessionStoreUnderTest {
  /// The store. Each test gets a new, empty store.
  SessionStore get store;

  /// Removes the data of the store after the test.
  Future<void> close();
}

/// Runs the conformance suite on a store that [build] makes. The suite calls [build] one time for each test.
///
/// The suite gives the time of each call to the store. It checks these rules:
///
/// - A created session comes back with each field and its data.
/// - A second session with the same hash gives a `Fail`.
/// - A session ends at its idle end and at its absolute end. A touch moves only the idle end.
/// - A rotation moves the session to a new hash, and the old hash finds nothing. Of two rotations at the same time,
///   only one gets the session.
/// - A deletion and a purge remove the sessions. A purge removes only the sessions that are not live.
///
/// ```dart
/// runSessionStoreConformance('InMemorySessionStore', () async => InMemorySessionStoreUnderTest());
/// ```
void runSessionStoreConformance(String name, Future<SessionStoreUnderTest> Function() build) {
  group('$name session store conformance', () {
    late SessionStoreUnderTest underTest;
    setUp(() async => underTest = await build());
    tearDown(() => underTest.close());

    final suite = _SessionSuite(() => underTest);
    _lifeTests(suite);
    _rotationTests(suite);
    _removalTests(suite);
  });
}

/// The tests of the creation and of the ends of a session.
void _lifeTests(_SessionSuite suite) {
  test('a created session comes back with each field and its data', () => suite.createdComesBack());
  test('a second session with the same hash gives a Fail', () => suite.sameHashFails());
  test('a session ends at its idle end, and a touch moves the idle end', () => suite.idleEndMoves());
  test('a touch does not move the absolute end', () => suite.absoluteEndStays());
}

/// The tests of the rotations.
void _rotationTests(_SessionSuite suite) {
  test('a rotation moves the session to a new hash', () => suite.rotationMovesHash());
  test('a rotation of a session that is not live gives null', () => suite.rotationOfDeadGivesNull());
  test('of two rotations at the same time, only one gets the session', () => suite.oneRotationWins());
}

/// The tests of the deletions and of the purge.
void _removalTests(_SessionSuite suite) {
  test('a deletion removes the session, and a second deletion passes', () => suite.deletionRemoves());
  test('a purge removes only the sessions that are not live', () => suite.purgeRemovesDead());
}

/// The time of the creation of each session in the suite.
final _start = DateTime.utc(2026, 12, 13, 9);

/// The idle time of each session in the suite.
const _idle = Duration(minutes: 30);

/// The steps and the tests of [runSessionStoreConformance]. Each test gets the store of the current test.
final class _SessionSuite {
  _SessionSuite(this._underTest);

  final SessionStoreUnderTest Function() _underTest;

  /// The store of the current test.
  SessionStore get store => _underTest().store;

  /// Gives a session with the [hash] of a token, created at [_start].
  Session session(String hash, {Map<String, Object?> data = const {}}) => .new(
    hash: Session.hashOf(hash),
    subject: 'usr_1',
    createdAt: _start,
    touchedAt: _start,
    idle: _idle,
    expiresAt: _start.add(const Duration(hours: 2)),
    data: data,
  );

  /// Finds the session of the token [hash], at the time [at] after [_start].
  Future<Session?> find(String hash, Duration at) async =>
      (await store.find(Session.hashOf(hash), now: _start.add(at))).valueOrNull;

  /// The test: a created session comes back with each field and its data.
  Future<void> createdComesBack() async {
    final data = {
      'token': 'upstream-1',
      'roles': ['admin'],
      'profile': {'name': 'Kim', 'age': 30, 'beta': true},
    };
    expect(await store.create(session('a', data: data)), isA<Pass<void>>());
    final found = (await find('a', const Duration(minutes: 1)))!;
    expect(found.hash, Session.hashOf('a'));
    expect(found.subject, 'usr_1');
    expect(found.data, data);
    expect(found.createdAt.isAtSameMomentAs(_start), isTrue);
    expect(found.touchedAt.isAtSameMomentAs(_start), isTrue);
    expect(found.idle, _idle);
    expect(found.expiresAt.isAtSameMomentAs(_start.add(const Duration(hours: 2))), isTrue);
    expect(await find('b', .zero), isNull);
  }

  /// The test: a second session with the same hash gives a Fail.
  Future<void> sameHashFails() async {
    await store.create(session('a'));
    expect(await store.create(session('a')), isA<Fail<void>>());
  }

  /// The test: a session ends at its idle end, and a touch moves the idle end.
  Future<void> idleEndMoves() async {
    await store.create(session('a'));
    expect(await find('a', _idle - const Duration(seconds: 1)), isNotNull);
    expect(await find('a', _idle), isNull);
    expect((await store.touch(Session.hashOf('a'), now: _start.add(_idle))).valueOrNull, isFalse);

    await store.create(session('b'));
    final touched = await store.touch(Session.hashOf('b'), now: _start.add(const Duration(minutes: 20)));
    expect(touched.valueOrNull, isTrue);
    expect(await find('b', const Duration(minutes: 49)), isNotNull);
    expect(await find('b', const Duration(minutes: 50)), isNull);
  }

  /// The test: a touch does not move the absolute end.
  Future<void> absoluteEndStays() async {
    await store.create(session('a'));
    for (var minutes = 20; minutes < 120; minutes += 20) {
      expect(
        (await store.touch(Session.hashOf('a'), now: _start.add(Duration(minutes: minutes)))).valueOrNull,
        isTrue,
      );
    }
    expect(await find('a', const Duration(minutes: 119)), isNotNull);
    expect(await find('a', const Duration(hours: 2)), isNull);
  }

  /// The test: a rotation moves the session to a new hash.
  Future<void> rotationMovesHash() async {
    await store.create(session('a', data: {'token': 'old'}));
    final at = _start.add(const Duration(minutes: 10));
    final rotated = await store.rotate(Session.hashOf('a'), Session.hashOf('b'), now: at, data: {'token': 'new'});
    expect(rotated.valueOrNull?.hash, Session.hashOf('b'));
    expect(await find('a', const Duration(minutes: 11)), isNull);
    final found = (await find('b', const Duration(minutes: 11)))!;
    expect(found.subject, 'usr_1');
    expect(found.data, {'token': 'new'});
    expect(found.createdAt.isAtSameMomentAs(_start), isTrue);
    expect(found.touchedAt.isAtSameMomentAs(at), isTrue);
    expect(found.expiresAt.isAtSameMomentAs(_start.add(const Duration(hours: 2))), isTrue);

    final kept = await store.rotate(Session.hashOf('b'), Session.hashOf('c'), now: at);
    expect(kept.valueOrNull?.data, {'token': 'new'});
  }

  /// The test: a rotation of a session that is not live gives null.
  Future<void> rotationOfDeadGivesNull() async {
    await store.create(session('a'));
    expect(
      (await store.rotate(Session.hashOf('a'), Session.hashOf('b'), now: _start.add(_idle))).valueOrNull,
      isNull,
    );
    expect((await store.rotate(Session.hashOf('x'), Session.hashOf('y'), now: _start)), isA<Pass<Session?>>());
  }

  /// The test: of two rotations at the same time, only one gets the session.
  Future<void> oneRotationWins() async {
    await store.create(session('a'));
    final results = await Future.wait([
      for (final next in ['b', 'c', 'd', 'e']) store.rotate(Session.hashOf('a'), Session.hashOf(next), now: _start),
    ]);
    expect(results.whereType<Fail<Session?>>(), isEmpty);
    expect(results.where((result) => result.valueOrNull != null), hasLength(1));
  }

  /// The test: a deletion removes the session, and a second deletion passes.
  Future<void> deletionRemoves() async {
    await store.create(session('a'));
    expect(await store.delete(Session.hashOf('a')), isA<Pass<void>>());
    expect(await find('a', .zero), isNull);
    expect(await store.delete(Session.hashOf('a')), isA<Pass<void>>());
  }

  /// The test: a purge removes only the sessions that are not live.
  Future<void> purgeRemovesDead() async {
    await store.create(session('a'));
    await store.create(session('b'));
    await store.touch(Session.hashOf('b'), now: _start.add(const Duration(minutes: 20)));
    final purged = await store.purge(now: _start.add(const Duration(minutes: 40)));
    expect(purged.valueOrNull, 1);
    expect(await find('b', const Duration(minutes: 40)), isNotNull);
    expect((await store.purge(now: _start.add(const Duration(minutes: 40)))).valueOrNull, 0);
  }
}

/// An [InMemorySessionStore], for [runSessionStoreConformance].
final class InMemorySessionStoreUnderTest implements SessionStoreUnderTest {
  @override
  final InMemorySessionStore store = InMemorySessionStore();

  @override
  Future<void> close() async {}
}
