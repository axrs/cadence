/// The group of tests that each conformance suite of a store uses.
library;

import 'package:test_api/scaffolding.dart' show group, setUp, tearDown;

/// Runs the [tests] of a store in the group [title], with a new store under test for each test.
///
/// Before each test, [build] makes the store under test. After each test, [close] closes it. The [tests] get a
/// function that gives the store under test of the current test.
void storeConformanceGroup<U>(
  String title,
  Future<U> Function() build, {
  required Future<void> Function(U underTest) close,
  required void Function(U Function() current) tests,
}) {
  group(title, () {
    late U underTest;

    setUp(() async => underTest = await build());
    tearDown(() => close(underTest));

    tests(() => underTest);
  });
}
