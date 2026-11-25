/// The check of a transaction before each call of a store.
///
/// Each store in memory calls its guard before each call. Thus the stores follow the time limit, the read-only state
/// and the isolation of their transaction, the same as a database server.
library;

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';

/// Checks if a store in memory can read, or can write if [write] is `true`.
///
/// The [row] is the id of the one row that the call reads. If [row] is `null`, the call can read each row of the
/// table, for example a search.
///
/// A `MemoryTransaction` gives this function to its stores. The function does these steps:
///
/// 1. It gives `Fail` after the time limit of the transaction, and for a write in a read-only transaction.
/// 2. For `Isolation.readCommitted`, it gets the rows that other transactions committed.
/// 3. It keeps the rows that the call reads. For `Isolation.serializable`, the commit compares them.
typedef MemoryGuard = Checked<void> Function({required bool write, String? row});

/// Gives the `Fail` of `work.check()` or of the [guard], or `null` if the store can continue.
///
/// Give [write] `true` for a call that changes a row. Give [row] if the call reads only that row. Each store in
/// memory calls this function before each call, so the stores check their transaction in the same way.
Fail<Never>? refusalOf(Work<Object?>? work, MemoryGuard? guard, {bool write = false, String? row}) {
  for (final check in [work?.check(), guard?.call(write: write, row: row)]) {
    if (check case Fail(:final issues)) return Fail(issues);
  }
  return null;
}
