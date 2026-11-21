/// A database in memory with transactions, for a local machine with no database server.
///
/// Each table is a map of rows. A `MemoryTransaction` gives the stores of the `*_store.dart` files on its own copy of
/// the rows. A root on Postgres uses `PgPool` in its place, and the handlers do not change.
library;

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';

import 'in_memory_idempotency_store.dart';
import 'in_memory_outbox_store.dart';
import 'memory_guard.dart';
import 'products/product.dart';
import 'products/product_store.dart';
import 'refunds/order.dart';
import 'refunds/order_store.dart';

/// The rows of one table, by id.
typedef MemoryRows = Map<String, Map<String, Object?>>;

/// The name of a table and the id of a row in it.
typedef _RowId = (String, String);

/// The table of the products.
const _products = 'products';

/// The table of the idempotency keys.
const _idempotency = 'idempotency';

/// The table of the outbox.
const _outbox = 'outbox';

/// The table of the orders.
const _orders = 'orders';

/// The table of the refunds.
const _refunds = 'refunds';

/// The committed rows of the shop, in memory.
///
/// Each request reads and writes in a [MemoryTransaction]. The database keeps a stamp for each row. A commit adds
/// one to the stamp of each row that it writes. Thus a commit can find a row that an other transaction changed.
final class MemoryDatabase {
  /// Makes the database with the [products]. The stores use [now] for the times of a change.
  ///
  /// Each commit waits for [commitDelay] before it applies the changes. Use a delay only to show a concurrent
  /// update: two requests that run at the same time then change the same row.
  MemoryDatabase({
    Iterable<Product> products = const [],
    Iterable<Order> orders = const [],
    DateTime Function()? now,
    this.commitDelay = Duration.zero,
  }) : now = now ?? DateTime.now {
    InMemoryProductStore.on(_tables[_products]!).putAll(products);
    orders.forEach(this.orders.put);
  }

  /// The committed rows of each table.
  final Map<String, MemoryRows> _tables = {_products: {}, _idempotency: {}, _outbox: {}, _orders: {}, _refunds: {}};

  /// The sequence of the ids of the products. Each transaction uses it.
  final _productIds = MemoryIdSequence();

  /// The stamp of each committed row. A commit compares the stamps to find a concurrent change.
  final Map<_RowId, int> _stamps = {};
  var _lastStamp = 0;

  /// The locks on the idempotency keys, by id. A lock is a claim in a transaction that is not committed.
  final Map<String, MemoryKeyLock> _locks = {};

  /// The clock of the stores.
  final DateTime Function() now;

  /// The time that each commit waits before it applies the changes. The default is no delay.
  final Duration commitDelay;

  /// Begins a transaction. The transaction sees the rows as they are now.
  ///
  /// - [readOnly]: if `true`, the stores refuse each write. A database gives an error for a write in a read-only
  ///   transaction, so the store gives `Unexpected`, and the response is `500`.
  /// - [timeout]: if not `null`, the stores refuse each call after this time, and the commit fails. They give
  ///   `DeadlineExceeded`, so the response is `504`.
  /// - [isolation]: what the reads see, and which commits are refused. See [MemoryTransaction.isolation].
  MemoryTransaction begin({
    bool readOnly = false,
    Duration? timeout,
    Isolation isolation = .repeatableRead,
  }) => MemoryTransaction._(
    this,
    {for (final MapEntry(:key, :value) in _tables.entries) key: Map.of(value)},
    Map.of(_stamps),
    readOnly: readOnly,
    deadline: timeout == null ? null : now().add(timeout),
    isolation: isolation,
  );

  /// A store that reads and writes the committed rows with no transaction. Use it only for a route with no work.
  ProductStore get products => InMemoryProductStore.on(_tables[_products]!, now: now, ids: _productIds);

  /// A store of the keys on the committed rows with no transaction. Use it only for a route with no work.
  IdempotencyStore get idempotency => InMemoryIdempotencyStore.on(_tables[_idempotency]!, now: now);

  /// The outbox on the committed rows, with no transaction. Use it to read the entries, or for a route with no work.
  InMemoryOutboxStore get outbox => InMemoryOutboxStore.on(_tables[_outbox]!, now: now);

  /// A store of the orders and the refunds on the committed rows. Use it only with no work.
  InMemoryOrderStore get orders => InMemoryOrderStore.on(_tables[_orders]!, _tables[_refunds]!);

  /// Applies the changes of [transaction], or gives `Conflict(reason: 'concurrent_update')` if an other commit
  /// changed one of the same rows. The method does not await, so no other commit can run between the check and
  /// the change. The locks of the transaction end in each case.
  Checked<void> _commit(MemoryTransaction transaction) {
    _unlock(transaction);
    if (transaction._check(write: false) case final Fail<void> late) return late;
    final changed = transaction._changed();
    final conflict =
        changed.any((id) => _stamps[id] != transaction._stamps[id]) ||
        _skuTwice(transaction, changed) ||
        (transaction.isolation == .serializable && changed.isNotEmpty && transaction._readChanged());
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
    return .ok;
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
/// The writes change only the rows of the transaction. [commit] applies them, and [rollback] drops them. The
/// [isolation] tells what the reads see.
final class MemoryTransaction {
  /// Makes the transaction. Only [MemoryDatabase.begin] calls it.
  MemoryTransaction._(
    this._database,
    this._tables,
    this._stamps, {
    required this.readOnly,
    required this.deadline,
    required this.isolation,
  }) : _start = {for (final MapEntry(:key, :value) in _tables.entries) key: Map.of(value)};

  /// What the reads see, and which commits are refused:
  ///
  /// - `readCommitted`: each call sees the rows that other transactions committed before the call. The commit
  ///   refuses a row that the transaction wrote if an other commit changed it after the last read.
  /// - `repeatableRead`: each call sees the rows at `begin`. The commit refuses a row that the transaction wrote if
  ///   an other commit changed it after `begin`. This is the default.
  /// - `serializable`: the same as `repeatableRead`. Also, if the transaction wrote a row, the commit refuses a row
  ///   that the transaction read and an other commit changed after `begin`. A search reads each row of the table, so
  ///   a new row also gives a refusal.
  ///
  /// Each refusal is `Conflict(reason: 'concurrent_update')`, so the engine runs the request again. The idempotency
  /// keys of the engine do not count as reads.
  final Isolation isolation;

  /// Whether the stores of the transaction refuse each write.
  final bool readOnly;

  /// The end of the time limit, or `null` if the transaction has no limit.
  final DateTime? deadline;

  /// The database that [commit] writes to.
  final MemoryDatabase _database;

  /// The stamps of the rows at the begin.
  final Map<_RowId, int> _stamps;

  /// The rows at the begin. The commit compares them for `Isolation.serializable`.
  final Map<String, MemoryRows> _start;

  /// A copy of the rows. The writes of the transaction change only this copy.
  final Map<String, MemoryRows> _tables;

  /// The rows that one call read, by table and id.
  final Set<_RowId> _readRows = {};

  /// The tables in which a call read each row, for example a search.
  final Set<String> _readTables = {};

  /// A store of the products on the rows of this transaction. It calls `work.check()` before each call.
  ProductStore products(Work<Object?> work) => InMemoryProductStore.on(
    _tables[_products]!,
    now: _database.now,
    work: work,
    guard: _guardOf(_products),
    ids: _database._productIds,
  );

  /// A store of the orders and the refunds on the rows of this transaction. It calls `work.check()` before each call.
  OrderStore orders(Work<Object?> work) => InMemoryOrderStore.on(
    _tables[_orders]!,
    _tables[_refunds]!,
    work: work,
    guard: _guardOf(_orders),
    refundGuard: _guardOf(_refunds),
  );

  /// A store of the idempotency keys on the rows of this transaction.
  ///
  /// A claim writes a row in the transaction, and locks the key until the commit or the rollback. If you give
  /// [work], the store calls `work.check()` before each claim and each completion.
  IdempotencyStore idempotency([Work<Object?>? work]) => InMemoryIdempotencyStore.on(
    _tables[_idempotency]!,
    now: _database.now,
    work: work,
    guard: _guardOf(_idempotency, reads: false),
    locks: MemoryKeyLocks(_database._locks, this),
  );

  /// The outbox on the rows of this transaction. It calls `work.check()` before each call.
  ///
  /// The outbox writes do not count as reads, so a `serializable` request does not conflict with the relay.
  OutboxStore outbox(Work<Object?> work) => InMemoryOutboxStore.on(
    _tables[_outbox]!,
    now: _database.now,
    work: work,
    guard: _guardOf(_outbox, reads: false),
  );

  /// Waits for the `commitDelay` of the database, and then applies the changes.
  ///
  /// If an other transaction changed one of the same rows first, gives `Fail` with
  /// `Conflict(reason: 'concurrent_update')`. Then the engine runs the request again.
  Future<Checked<void>> commit() async {
    if (_database.commitDelay > .zero) await Future<void>.delayed(_database.commitDelay);
    return _database._commit(this);
  }

  /// Drops the changes, and ends the locks of the transaction.
  Checked<void> rollback() {
    _database._unlock(this);
    return .ok;
  }

  /// The guard of the stores on the [table]. If [reads] is `false`, the guard does not keep the reads.
  MemoryGuard _guardOf(String table, {bool reads = true}) => ({required bool write, String? row}) {
    if (_check(write: write) case final Fail<void> refused) return refused;
    if (isolation == .readCommitted) _refresh(table);
    if (reads) row == null ? _readTables.add(table) : _readRows.add((table, row));
    return Checked.ok;
  };

  /// Gives `Fail` with `DeadlineExceeded` after the [deadline]. Gives `Fail` with `Unexpected` for a [write] in a
  /// read-only transaction.
  Checked<void> _check({required bool write}) {
    if (deadline case final deadline? when !_database.now().isBefore(deadline)) {
      return Fail(Issues.single(const DeadlineExceeded()));
    }
    if (write && readOnly) {
      return Fail(Issues.single(Unexpected(StateError('The transaction is read-only. It cannot write.'))));
    }
    return .ok;
  }

  /// Gets the committed rows of the [table] that the transaction did not write. The stamps of these rows also
  /// change, so the commit compares a written row with its last read.
  void _refresh(String table) {
    final committed = _database._tables[table]!;
    final rows = _tables[table]!;
    final start = _start[table]!;
    for (final id in {...committed.keys, ...rows.keys}) {
      if (!identical(start[id], rows[id])) continue;
      if (committed[id] case final data?) {
        start[id] = data;
        rows[id] = data;
      } else {
        rows.remove(id);
        start.remove(id);
      }
      if (_database._stamps[(table, id)] case final stamp?) {
        _stamps[(table, id)] = stamp;
      } else {
        _stamps.remove((table, id));
      }
    }
  }

  /// Whether an other commit changed a row that the transaction read, after `begin`.
  bool _readChanged() {
    bool changed(_RowId id) => _database._stamps[id] != _stamps[id];
    return _readRows.any(changed) ||
        {..._database._stamps.keys, ..._stamps.keys}.any((id) => _readTables.contains(id.$1) && changed(id));
  }

  /// The rows that the transaction added, changed or removed. A write puts a new map, so a row that has the same
  /// map as at the start did not change.
  Set<_RowId> _changed() => {
    for (final MapEntry(key: table, value: rows) in _tables.entries)
      for (final id in {...?_start[table]?.keys, ...rows.keys})
        if (!identical(_start[table]![id], rows[id])) (table, id),
  };
}
