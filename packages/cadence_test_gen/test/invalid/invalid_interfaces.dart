// Interfaces that the generator refuses, each with a problem.
@Mk([Bad, Empty, NoteStore, ArchiveStore])
library;

import 'package:cadence_test/cadence_test.dart';

import '../fixtures/note_store.dart';

/// An interface with each problem.
abstract interface class Bad {
  /// A getter.
  int get size;

  /// A method that does not give a `Future`.
  int now();

  /// A generic method.
  Future<T> read<T>();

  /// A method with the name of a member of the test classes.
  Future<void> describe();
}

/// An interface with no methods.
abstract interface class Empty {}
