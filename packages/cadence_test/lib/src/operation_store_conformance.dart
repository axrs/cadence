/// The conformance suite of the stores of the long-running operations.
library;

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:matcher/expect.dart';
import 'package:test_api/scaffolding.dart' show test;
import 'store_conformance_group.dart';

/// A store of operations in a conformance test.
abstract interface class OperationStoreUnderTest {
  /// The store. Each test gets a new, empty store.
  OperationStore get store;

  /// Removes the data of the store after the test.
  Future<void> close();
}

/// Runs the conformance suite on a store of operations that [build] makes. The suite calls [build] one time for
/// each test.
///
/// Each store must pass the suite. It checks these points:
///
/// - The store keeps each value of a status and the caller.
/// - An id is unique.
/// - `update` keeps the caller.
/// - `purge` removes only the old finished operations.
///
/// ```dart
/// runOperationStoreConformance('InMemoryOperationStore', () async => InMemoryOperationStoreUnderTest());
/// ```
void runOperationStoreConformance(String name, Future<OperationStoreUnderTest> Function() build) =>
    storeConformanceGroup(
      '$name operation store conformance',
      build,
      close: (underTest) => underTest.close(),
      tests: (current) {
        final suite = _OperationSuite(current);
        test('create keeps the status and the caller, and find gives them', () => suite.createKeepsCaller());
        test('a second create with the same id gives Conflict', () => suite.sameIdIsConflict());
        test('update keeps the caller and each value of the status', () => suite.updateKeepsCaller());
        test('update does not change a finished state, and gives Conflict', () => suite.finishedStateStays());
        test('update of an unknown operation gives NotFound', () => suite.unknownUpdateIsNotFound());
        test(
          'purge removes only the finished operations whose last change is before the time',
          () => suite.purgeRemovesOldFinished(),
        );
      },
    );

/// The time of the first status of each operation in the suite.
final _start = DateTime.utc(2026, 12, 10, 9);

/// Gives the pending status of the operation [id], at the start.
OperationStatus _pending(String id) => OperationStatus.pending(id, 'ExportOrders', _start);

/// The steps and the tests of [runOperationStoreConformance]. Each test gets the store of the current test.
final class _OperationSuite {
  _OperationSuite(this._underTest);

  final OperationStoreUnderTest Function() _underTest;

  /// The store of the current test.
  OperationStore get store => _underTest().store;

  /// Finds the operation [id], or fails the test if the store fails.
  Future<StoredOperation?> find(String id) async => switch (await store.find(id)) {
    Pass(:final value) => value,
    Fail(:final issues) => fail('find($id) failed: $issues'),
  };

  /// Expects that the operation [id] has the [status] and the [subject].
  Future<void> expectStored(String id, OperationStatus status, {String? subject}) async {
    final found = await find(id);
    expect(found?.subject, subject);
    expect(OperationStatus.toData(found!.status), OperationStatus.toData(status));
  }

  /// The test: create keeps the status and the caller, and find gives them.
  Future<void> createKeepsCaller() async {
    final pending = _pending('op_1');
    expect(await store.create(StoredOperation(pending, subject: 'usr_1', tenant: 'acme')), isA<Pass<void>>());
    await expectStored('op_1', pending, subject: 'usr_1');
    expect((await find('op_1'))?.tenant, 'acme');
    expect(await find('op_unknown'), isNull);
  }

  /// The test: a second create with the same id gives Conflict.
  Future<void> sameIdIsConflict() async {
    await store.create(StoredOperation(_pending('op_1')));
    final again = await store.create(StoredOperation(_pending('op_1'), subject: 'usr_2'));
    expect(again.issuesOrNull?.firstOrNull?.kind, isA<Conflict>());
    expect((await find('op_1'))?.subject, isNull);
  }

  /// The test: update keeps the caller and each value of the status.
  Future<void> updateKeepsCaller() async {
    final pending = _pending('op_1');
    await store.create(StoredOperation(pending, subject: 'usr_1'));
    final running = pending.to(.running, _start.add(const Duration(seconds: 1)), fraction: 0.5, note: 'half');
    final failed = running.to(
      .failed,
      _start.add(const Duration(seconds: 2)),
      failure: Problem.toData(Issues.single(const NotFound('month'))),
    );
    for (final status in [running, failed]) {
      expect(await store.update(status), isA<Pass<void>>());
      await expectStored('op_1', status, subject: 'usr_1');
    }
    await updateKeepsLocation();
  }

  /// Expects that the update to `succeeded` keeps the location of the result.
  Future<void> updateKeepsLocation() async {
    final second = _pending('op_2');
    await store.create(StoredOperation(second));
    await store.update(second.to(.succeeded, _start, fraction: 1, resultAt: Uri.parse('/files/1.csv')));
    expect((await find('op_2'))?.status.location, Uri.parse('/files/1.csv'));
  }

  /// The test: update does not change a finished state, and gives Conflict.
  Future<void> finishedStateStays() async {
    final pending = _pending('op_1');
    await store.create(StoredOperation(pending));
    final cancelled = pending.to(.cancelled, _start.add(const Duration(seconds: 1)), note: 'cancelled by the caller');
    expect(await store.update(cancelled), isA<Pass<void>>());
    final late = pending.to(.running, _start.add(const Duration(seconds: 2)), fraction: 0.6);
    final refused = await store.update(late);
    expect([...?refused.issuesOrNull?.map((issue) => issue.kind)], [OperationStore.operationFinished]);
    expect((await find('op_1'))?.status.state, OperationState.cancelled);
  }

  /// The test: update of an unknown operation gives NotFound.
  Future<void> unknownUpdateIsNotFound() async {
    final missing = await store.update(_pending('op_1'));
    expect(missing.issuesOrNull?.firstOrNull?.kind, isA<NotFound>());
  }

  /// The test: purge removes only the finished operations whose last change is before the time.
  Future<void> purgeRemovesOldFinished() async {
    final later = _start.add(const Duration(days: 1));
    for (final id in ['op_1', 'op_2', 'op_3']) {
      await store.create(StoredOperation(_pending(id)));
    }
    await store.update(_pending('op_2').to(.succeeded, _start));
    await store.update(_pending('op_3').to(.cancelled, later));
    expect((await store.purge(before: later)).valueOrNull, 1);
    expect(await find('op_1'), isNotNull);
    expect(await find('op_2'), isNull);
    expect(await find('op_3'), isNotNull);
  }
}
