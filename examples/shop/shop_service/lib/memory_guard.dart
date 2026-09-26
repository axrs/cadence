/// The check of a transaction before each call of a store.
library;

import 'package:cadence_contract/cadence_contract.dart';

/// Checks if a store in memory can read, or can write if [write] is `true`.
///
/// A `MemoryTransaction` gives this function to its stores. It gives `Fail` after the time limit of the
/// transaction, and for a write in a read-only transaction.
typedef MemoryGuard = Checked<void> Function({required bool write});
