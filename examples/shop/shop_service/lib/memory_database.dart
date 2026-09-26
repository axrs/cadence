/// A database in memory with transactions, for a local machine with no database server.
library;

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';

import 'memory_idempotency_store.dart';
import 'products/product.dart';
import 'products/product_store.dart';

/// The rows of one table, by id.
typedef MemoryRows = Map<String, Map<String, Object?>>;

/// The name of a table and the id of a row in it.
typedef _RowId = (String table, String id);

/// The table of the products.
const _products = 'products';

/// The table of the idempotency keys.
const _idempotency = 'idempotency';

/// The committed rows of the shop, in memory.
///
/// Each request reads and writes in a [MemoryTransaction]. The database keeps a stamp for each row. A commit adds
/// one to the stamp of each row that it writes. Thus a commit can find a row that an other transaction changed.
final class MemoryDatabase {
  /// Makes the database with the [products]. The stores use [now] for the times of a change.
  MemoryDatabase({Iterable<Product> products = const [], DateTime Function()? now}) : now = now ?? DateTime.now {
    MemoryProductStore.on(_tables[_products]!).putAll(products);
  }

  final Map<String, MemoryRows> _tables = {_products: {}, _idempotency: {}};
  final Map<_RowId, int> _stamps = {};
  var _lastStamp = 0;

  /// The locks on the idempotency keys, by id. A lock is a claim in a transaction that is not committed.
  final Map<String, MemoryKeyLock> _locks = {};

  /// The clock of the stores.
  final DateTime Function() now;

  /// Begins a transaction. The transaction sees the rows as they are now.
  ///
  /// - [readOnly]: if `true`, the stores refuse each write. A database gives an error for a write in a read-only
  ///   transaction, so the store gives `Unexpected`, and the response is `500`.
  /// - [timeout]: if not `null`, the stores refuse each call after this time, and the commit fails. They give
  ///   `DeadlineExceeded`, so the response is `504`.
  MemoryTransaction begin({bool readOnly = false, Duration? timeout}) => MemoryTransaction._(
    this,
    {for (final MapEntry(:key, :value) in _tables.entries) key: Map.of(value)},
    Map.of(_stamps),
    readOnly: readOnly,
    deadline: timeout == null ? null : now().add(timeout),
  );

  /// A store that reads and writes the committed rows with no transaction. Use it only for a route with no work.
  ProductStore get products => MemoryProductStore.on(_tables[_products]!, now: now);

  /// A store of the keys on the committed rows with no transaction. Use it only for a route with no work.
  IdempotencyStore get idempotency => MemoryIdempotencyStore.on(_tables[_idempotency]!, now: now);

  /// Applies the changes of [transaction], or gives `Conflict(reason: 'concurrent_update')` if an other commit
  /// changed one of the same rows. The method does not await, so no other commit can run between the check and
  /// the change. The locks of the transaction end in each case.
  Checked<void> _commit(MemoryTransaction transaction) {
    _unlock(transaction);
    if (transaction._guard(write: false) case final Fail<void> late) return late;
    final changed = transaction._changed();
    final conflict = changed.any((id) => _stamps[id] != transaction._stamps[id]) || _skuTwice(transaction, changed);
    if (conflict) return Fail(Issues.single(const Conflict(reason: 'concurrent_update')));
    for (final id in changed) {
      final (table, key) = id;
      if (transaction._tables[table]![key] case final data?) {
        _tables[table]![key] = data;
      } else {
        _tables[table]!.remove(key);
      }
      _stamps[id] = ++_lastStamp;
    }
    return Checked.ok;
  }

  /// Removes the locks of [transaction].
  void _unlock(MemoryTransaction transaction) => _locks.removeWhere((_, lock) => lock.owner == transaction);

  /// Whether a product that [transaction] wrote has the SKU of a product that the transaction did not write.
  ///
  /// A database gives the same result with a unique index on the SKU.
  bool _skuTwice(MemoryTransaction transaction, Set<_RowId> changed) {
    final others = {
      for (final MapEntry(:key, :value) in _tables[_products]!.entries)
        if (!changed.contains((_products, key))) value['sku'],
    };
    return changed.any((id) => id.$1 == _products && others.contains(transaction._tables[_products]![id.$2]?['sku']));
  }
}

/// One transaction of a [MemoryDatabase].
///
/// The reads see the rows at [MemoryDatabase.begin]. The writes change only the rows of the transaction. [commit]
/// applies them, and [rollback] drops them.
final class MemoryTransaction {
  MemoryTransaction._(this._database, this._tables, this._stamps, {required this.readOnly, required this.deadline})
    : _start = {for (final MapEntry(:key, :value) in _tables.entries) key: Map.of(value)};

  /// Whether the stores of the transaction refuse each write.
  final bool readOnly;

  /// The end of the time limit, or `null` if the transaction has no limit.
  final DateTime? deadline;

  final MemoryDatabase _database;
  final Map<_RowId, int> _stamps;
  final Map<String, MemoryRows> _start;
  final Map<String, MemoryRows> _tables;

  /// A store of the products on the rows of this transaction. It calls `work.check()` before each call.
  ProductStore products(Work<Object?> work) =>
      MemoryProductStore.on(_tables[_products]!, now: _database.now, work: work, guard: _guard);

  /// A store of the idempotency keys on the rows of this transaction.
  ///
  /// A claim writes a row in the transaction, and locks the key until the commit or the rollback. If you give
  /// [work], the store calls `work.check()` before each claim and each completion.
  IdempotencyStore idempotency([Work<Object?>? work]) => MemoryIdempotencyStore.on(
    _tables[_idempotency]!,
    now: _database.now,
    work: work,
    guard: _guard,
    locks: MemoryKeyLocks(_database._locks, this),
  );

  /// Applies the changes. If an other transaction changed one of the same rows first, gives `Fail` with
  /// `Conflict(reason: 'concurrent_update')`. Then the engine runs the request again.
  Checked<void> commit() => _database._commit(this);

  /// Drops the changes, and ends the locks of the transaction.
  Checked<void> rollback() {
    _database._unlock(this);
    return Checked.ok;
  }

  /// Gives `Fail` with `DeadlineExceeded` after the [deadline]. Gives `Fail` with `Unexpected` for a [write] in a
  /// read-only transaction.
  Checked<void> _guard({required bool write}) {
    if (deadline case final deadline? when !_database.now().isBefore(deadline)) {
      return Fail(Issues.single(const DeadlineExceeded()));
    }
    if (write && readOnly) {
      return Fail(Issues.single(Unexpected(StateError('The transaction is read-only. It cannot write.'))));
    }
    return Checked.ok;
  }

  /// The rows that the transaction added, changed or removed. A write puts a new map, so a row that has the same
  /// map as at the start did not change.
  Set<_RowId> _changed() => {
    for (final MapEntry(key: table, value: rows) in _tables.entries)
      for (final id in {..._start[table]!.keys, ...rows.keys})
        if (!identical(_start[table]![id], rows[id])) (table, id),
  };
}
