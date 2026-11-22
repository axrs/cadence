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
    SessionStore store() => underTest.store;

    setUp(() async => underTest = await build());
    tearDown(() => underTest.close());

    final start = DateTime.utc(2026, 12, 13, 9);
    const idle = Duration(minutes: 30);

    Session session(String hash, {Map<String, Object?> data = const {}}) => Session(
      hash: Session.hashOf(hash),
      subject: 'usr_1',
      createdAt: start,
      touchedAt: start,
      idle: idle,
      expiresAt: start.add(const Duration(hours: 2)),
      data: data,
    );

    Future<Session?> find(String hash, Duration at) async =>
        (await store().find(Session.hashOf(hash), now: start.add(at))).valueOrNull;

    test('a created session comes back with each field and its data', () async {
      final data = {
        'token': 'upstream-1',
        'roles': ['admin'],
        'profile': {'name': 'Kim', 'age': 30, 'beta': true},
      };
      expect(await store().create(session('a', data: data)), isA<Pass<void>>());
      final found = (await find('a', const Duration(minutes: 1)))!;
      expect(found.hash, Session.hashOf('a'));
      expect(found.subject, 'usr_1');
      expect(found.data, data);
      expect(found.createdAt.isAtSameMomentAs(start), isTrue);
      expect(found.touchedAt.isAtSameMomentAs(start), isTrue);
      expect(found.idle, idle);
      expect(found.expiresAt.isAtSameMomentAs(start.add(const Duration(hours: 2))), isTrue);
      expect(await find('b', Duration.zero), isNull);
    });

    test('a second session with the same hash gives a Fail', () async {
      await store().create(session('a'));
      expect(await store().create(session('a')), isA<Fail<void>>());
    });

    test('a session ends at its idle end, and a touch moves the idle end', () async {
      await store().create(session('a'));
      expect(await find('a', idle - const Duration(seconds: 1)), isNotNull);
      expect(await find('a', idle), isNull);
      expect((await store().touch(Session.hashOf('a'), now: start.add(idle))).valueOrNull, isFalse);

      await store().create(session('b'));
      final touched = await store().touch(Session.hashOf('b'), now: start.add(const Duration(minutes: 20)));
      expect(touched.valueOrNull, isTrue);
      expect(await find('b', const Duration(minutes: 49)), isNotNull);
      expect(await find('b', const Duration(minutes: 50)), isNull);
    });

    test('a touch does not move the absolute end', () async {
      await store().create(session('a'));
      for (var minutes = 20; minutes < 120; minutes += 20) {
        expect(
          (await store().touch(Session.hashOf('a'), now: start.add(Duration(minutes: minutes)))).valueOrNull,
          isTrue,
        );
      }
      expect(await find('a', const Duration(minutes: 119)), isNotNull);
      expect(await find('a', const Duration(hours: 2)), isNull);
    });

    test('a rotation moves the session to a new hash', () async {
      await store().create(session('a', data: {'token': 'old'}));
      final at = start.add(const Duration(minutes: 10));
      final rotated = await store().rotate(Session.hashOf('a'), Session.hashOf('b'), now: at, data: {'token': 'new'});
      expect(rotated.valueOrNull?.hash, Session.hashOf('b'));
      expect(await find('a', const Duration(minutes: 11)), isNull);
      final found = (await find('b', const Duration(minutes: 11)))!;
      expect(found.subject, 'usr_1');
      expect(found.data, {'token': 'new'});
      expect(found.createdAt.isAtSameMomentAs(start), isTrue);
      expect(found.touchedAt.isAtSameMomentAs(at), isTrue);
      expect(found.expiresAt.isAtSameMomentAs(start.add(const Duration(hours: 2))), isTrue);

      final kept = await store().rotate(Session.hashOf('b'), Session.hashOf('c'), now: at);
      expect(kept.valueOrNull?.data, {'token': 'new'});
    });

    test('a rotation of a session that is not live gives null', () async {
      await store().create(session('a'));
      expect(
        (await store().rotate(Session.hashOf('a'), Session.hashOf('b'), now: start.add(idle))).valueOrNull,
        isNull,
      );
      expect((await store().rotate(Session.hashOf('x'), Session.hashOf('y'), now: start)), isA<Pass<Session?>>());
    });

    test('of two rotations at the same time, only one gets the session', () async {
      await store().create(session('a'));
      final results = await Future.wait([
        for (final next in ['b', 'c', 'd', 'e']) store().rotate(Session.hashOf('a'), Session.hashOf(next), now: start),
      ]);
      expect(results.whereType<Fail<Session?>>(), isEmpty);
      expect(results.where((result) => result.valueOrNull != null), hasLength(1));
    });

    test('a deletion removes the session, and a second deletion passes', () async {
      await store().create(session('a'));
      expect(await store().delete(Session.hashOf('a')), isA<Pass<void>>());
      expect(await find('a', Duration.zero), isNull);
      expect(await store().delete(Session.hashOf('a')), isA<Pass<void>>());
    });

    test('a purge removes only the sessions that are not live', () async {
      await store().create(session('a'));
      await store().create(session('b'));
      await store().touch(Session.hashOf('b'), now: start.add(const Duration(minutes: 20)));
      final purged = await store().purge(now: start.add(const Duration(minutes: 40)));
      expect(purged.valueOrNull, 1);
      expect(await find('b', const Duration(minutes: 40)), isNotNull);
      expect((await store().purge(now: start.add(const Duration(minutes: 40)))).valueOrNull, 0);
    });
  });
}

/// An [InMemorySessionStore], for [runSessionStoreConformance].
final class InMemorySessionStoreUnderTest implements SessionStoreUnderTest {
  @override
  final InMemorySessionStore store = InMemorySessionStore();

  @override
  Future<void> close() async {}
}
