/// The conformance suite of the stores of the long-running operations.
library;

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:matcher/expect.dart';
import 'package:test_api/scaffolding.dart' show group, setUp, tearDown, test;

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
void runOperationStoreConformance(String name, Future<OperationStoreUnderTest> Function() build) {
  group('$name operation store conformance', () {
    late OperationStoreUnderTest underTest;

    setUp(() async => underTest = await build());
    tearDown(() => underTest.close());

    final start = DateTime.utc(2026, 12, 10, 9);
    final pending = OperationStatus.pending('op_1', 'ExportOrders', start);

    Future<StoredOperation?> find(String id) async => switch (await underTest.store.find(id)) {
      Pass(:final value) => value,
      Fail(:final issues) => fail('find($id) failed: $issues'),
    };

    test('create keeps the status and the caller, and find gives them', () async {
      final created = await underTest.store.create(StoredOperation(pending, subject: 'usr_1', tenant: 'acme'));
      expect(created, isA<Pass<void>>());
      final found = await find('op_1');
      expect(found?.subject, 'usr_1');
      expect(found?.tenant, 'acme');
      expect(OperationStatus.toData(found!.status), OperationStatus.toData(pending));
      expect(await find('op_unknown'), isNull);
    });

    test('a second create with the same id gives Conflict', () async {
      await underTest.store.create(StoredOperation(pending));
      final again = await underTest.store.create(StoredOperation(pending, subject: 'usr_2'));
      expect(again.issuesOrNull?.firstOrNull?.kind, isA<Conflict>());
      expect((await find('op_1'))?.subject, isNull);
    });

    test('update keeps the caller and each value of the status', () async {
      await underTest.store.create(StoredOperation(pending, subject: 'usr_1'));
      final running = pending.to(.running, start.add(const Duration(seconds: 1)), fraction: 0.5, note: 'half');
      final failed = running.to(
        .failed,
        start.add(const Duration(seconds: 2)),
        failure: Problem.toData(Issues.single(const NotFound('month'))),
      );
      for (final status in [running, failed]) {
        expect(await underTest.store.update(status), isA<Pass<void>>());
        final found = await find('op_1');
        expect(found?.subject, 'usr_1');
        expect(OperationStatus.toData(found!.status), OperationStatus.toData(status));
      }
      final second = OperationStatus.pending('op_2', 'ExportOrders', start);
      await underTest.store.create(StoredOperation(second));
      final succeeded = second.to(.succeeded, start, fraction: 1, resultAt: Uri.parse('/files/1.csv'));
      await underTest.store.update(succeeded);
      expect((await find('op_2'))?.status.location, Uri.parse('/files/1.csv'));
    });

    test('update does not change a finished state, and gives Conflict', () async {
      await underTest.store.create(StoredOperation(pending));
      final cancelled = pending.to(.cancelled, start.add(const Duration(seconds: 1)), note: 'cancelled by the caller');
      expect(await underTest.store.update(cancelled), isA<Pass<void>>());
      final late = pending.to(.running, start.add(const Duration(seconds: 2)), fraction: 0.6);
      final refused = await underTest.store.update(late);
      expect([...?refused.issuesOrNull?.map((issue) => issue.kind)], [OperationStore.operationFinished]);
      expect((await find('op_1'))?.status.state, OperationState.cancelled);
    });

    test('update of an unknown operation gives NotFound', () async {
      final missing = await underTest.store.update(pending);
      expect(missing.issuesOrNull?.firstOrNull?.kind, isA<NotFound>());
    });

    test('purge removes only the finished operations whose last change is before the time', () async {
      final later = start.add(const Duration(days: 1));
      await underTest.store.create(StoredOperation(pending));
      await underTest.store.create(StoredOperation(OperationStatus.pending('op_2', 'ExportOrders', start)));
      await underTest.store.create(StoredOperation(OperationStatus.pending('op_3', 'ExportOrders', start)));
      await underTest.store.update(OperationStatus.pending('op_2', 'ExportOrders', start).to(.succeeded, start));
      await underTest.store.update(OperationStatus.pending('op_3', 'ExportOrders', start).to(.cancelled, later));
      expect((await underTest.store.purge(before: later)).valueOrNull, 1);
      expect(await find('op_1'), isNotNull);
      expect(await find('op_2'), isNull);
      expect(await find('op_3'), isNotNull);
    });
  });
}
