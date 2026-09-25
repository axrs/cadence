/// A database in memory with transactions, for a local machine with no database server.
library;

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';

import 'products/product.dart';
import 'products/product_store.dart';

/// The rows of the table `products`, by id.
typedef MemoryRows = Map<String, Map<String, Object?>>;

/// The committed rows of the shop, in memory.
///
/// Each request reads and writes in a [MemoryTransaction]. The database keeps a stamp for each row. A commit adds
/// one to the stamp of each row that it writes. Thus a commit can find a row that an other transaction changed.
final class MemoryDatabase {
  /// Makes the database with the [products]. The stores use [now] for the times of a change.
  MemoryDatabase({Iterable<Product> products = const [], DateTime Function()? now}) : now = now ?? DateTime.now {
    MemoryProductStore.on(_rows).putAll(products);
  }

  final MemoryRows _rows = {};
  final Map<String, int> _stamps = {};
  var _lastStamp = 0;

  /// The clock of the stores.
  final DateTime Function() now;

  /// Begins a transaction. The transaction sees the rows as they are now.
  MemoryTransaction begin() => MemoryTransaction._(this, Map.of(_rows), Map.of(_stamps));

  /// A store that reads and writes the committed rows with no transaction. Use it only for a route with no work.
  ProductStore get products => MemoryProductStore.on(_rows, now: now);

  /// Applies the changes of [transaction], or gives `Conflict(reason: 'concurrent_update')` if an other commit
  /// changed one of the same rows. The method does not await, so no other commit can run between the check and
  /// the change.
  Checked<void> _commit(MemoryTransaction transaction) {
    final changed = transaction._changed();
    final conflict = changed.any((id) => _stamps[id] != transaction._stamps[id]) || _skuTwice(transaction, changed);
    if (conflict) return Fail(Issues.single(const Conflict(reason: 'concurrent_update')));
    for (final id in changed) {
      if (transaction.rows[id] case final data?) {
        _rows[id] = data;
      } else {
        _rows.remove(id);
      }
      _stamps[id] = ++_lastStamp;
    }
    return Checked.ok;
  }

  /// Whether a row that [transaction] wrote has the SKU of a row that the transaction did not write.
  ///
  /// A database gives the same result with a unique index on the SKU.
  bool _skuTwice(MemoryTransaction transaction, Set<String> changed) {
    final others = {
      for (final MapEntry(:key, :value) in _rows.entries)
        if (!changed.contains(key)) value['sku'],
    };
    return changed.any((id) => others.contains(transaction.rows[id]?['sku']));
  }
}

/// One transaction of a [MemoryDatabase].
///
/// The reads see the rows at [MemoryDatabase.begin]. The writes change only the [rows] of the transaction. [commit]
/// applies them, and [rollback] drops them.
final class MemoryTransaction {
  MemoryTransaction._(this._database, this.rows, this._stamps) : _start = Map.of(rows);

  final MemoryDatabase _database;
  final Map<String, int> _stamps;
  final MemoryRows _start;

  /// The rows that the transaction sees and writes.
  final MemoryRows rows;

  /// A store of the products on the [rows] of this transaction. It calls `work.check()` before each call.
  ProductStore products(Work<Object?> work) => MemoryProductStore.on(rows, now: _database.now, work: work);

  /// Applies the changes. If an other transaction changed one of the same rows first, gives `Fail` with
  /// `Conflict(reason: 'concurrent_update')`. Then the engine runs the request again.
  Checked<void> commit() => _database._commit(this);

  /// Drops the changes.
  Checked<void> rollback() => Checked.ok;

  /// The ids of the rows that the transaction added, changed or removed. A write puts a new map, so a row that
  /// has the same map as at the start did not change.
  Set<String> _changed() => {
    for (final id in {..._start.keys, ...rows.keys})
      if (!identical(_start[id], rows[id])) id,
  };
}
