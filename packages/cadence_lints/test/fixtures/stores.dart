// The fixtures of `prefer_checked_store`.
//
// A comment `expect_lint: <rule>` tells that the rule finds the next line.
import 'dart:async';

import 'package:cadence_contract/cadence_contract.dart';

abstract interface class NoteStore {
  Future<Checked<String>> find(String id);

  Future<Pass<void>> ping();

  // expect_lint: prefer_checked_store
  Future<String> title(String id);

  // expect_lint: prefer_checked_store
  FutureOr<int> count();

  // expect_lint: prefer_checked_store
  Future<void> delete(String id);

  int size();

  Future<int> get total;
}

abstract class InMemoryNoteStore implements NoteStore {
  static Future<int> open() async => 1;

  @override
  Future<String> title(String id) async => id;

  Future<int> _load() async => 1;

  Future<Checked<int>> load() async => Pass(await _load());
}

// The name of the class does not end with `Store`. The rule does not examine it.
final class NoteCache {
  Future<int> count() async => 1;
}
