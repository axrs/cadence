/// A database in memory with transactions, for a local machine with no database server.
library;

import 'package:cadence_contract/cadence_contract.dart';

/// The name of a table and the key of a row in it.
typedef RowId = (String table, String key);

/// The rows that a store reads and writes: the committed rows of a [TodoDatabase], or a [TodoTransaction].
///
/// Each value must not change after a write. To change a row, write a new value.
abstract interface class TodoTables {
  /// Gives the value of the row [key] in [table], or `null` if there is no row.
  T? read<T extends Object>(String table, String key);

  /// Gives each value in [table].
  Iterable<T> all<T extends Object>(String table);

  /// Puts [value] in the row [key] of [table]. If [value] is `null`, removes the row.
  void write(String table, String key, Object? value);
}

/// The committed rows of the to-do service, in memory.
///
/// Each request reads and writes in a [TodoTransaction]. The database keeps a stamp for each row. A commit adds one
/// to the stamp of each row that it writes. Thus a commit finds a row that an other transaction changed after the
/// begin, and gives `Conflict(reason: 'concurrent_update')`. The engine then runs the request again.
final class TodoDatabase implements TodoTables {
  /// Makes an empty database. The stores use [now] for the times of the outbox.
  TodoDatabase({DateTime Function()? now}) : now = now ?? DateTime.now;

  /// The clock of the stores.
  final DateTime Function() now;

  final Map<String, Map<String, Object>> _tables = {};
  final Map<RowId, int> _stamps = {};
  var _lastStamp = 0;

  /// Begins a transaction. The transaction sees the rows as they are now.
  TodoTransaction begin() => TodoTransaction._(this, {
    for (final MapEntry(:key, :value) in _tables.entries) key: Map.of(value),
  }, Map.of(_stamps));

  @override
  T? read<T extends Object>(String table, String key) => _tables[table]?[key] as T?;

  @override
  Iterable<T> all<T extends Object>(String table) => (_tables[table]?.values ?? const []).cast<T>();

  /// Writes the row with no transaction, and adds one to its stamp. Thus an open transaction that also writes the
  /// row does not commit.
  @override
  void write(String table, String key, Object? value) {
    final rows = _tables.putIfAbsent(table, () => {});
    if (value == null) {
      rows.remove(key);
    } else {
      rows[key] = value;
    }
    _stamps[(table, key)] = ++_lastStamp;
  }

  /// Applies the writes of [transaction], or gives `Conflict` if an other commit changed one of the same rows. The
  /// method does not await, so no other commit can run between the check and the change.
  Checked<void> _commit(TodoTransaction transaction) {
    final changed = transaction._changed;
    if (changed.any((id) => _stamps[id] != transaction._stamps[id])) {
      return Fail(Issues.single(const Conflict(reason: 'concurrent_update')));
    }
    for (final (table, key) in changed) {
      write(table, key, transaction.read(table, key));
    }
    return Checked.ok;
  }
}

/// One transaction of a [TodoDatabase].
///
/// The writes change only the rows of the transaction. [commit] applies them, and [rollback] drops them.
final class TodoTransaction implements TodoTables {
  TodoTransaction._(this._database, this._tables, this._stamps);

  final TodoDatabase _database;
  final Map<String, Map<String, Object>> _tables;
  final Map<RowId, int> _stamps;
  final Set<RowId> _changed = {};

  @override
  T? read<T extends Object>(String table, String key) => _tables[table]?[key] as T?;

  @override
  Iterable<T> all<T extends Object>(String table) => (_tables[table]?.values ?? const []).cast<T>();

  @override
  void write(String table, String key, Object? value) {
    final rows = _tables.putIfAbsent(table, () => {});
    if (value == null) {
      rows.remove(key);
    } else {
      rows[key] = value;
    }
    _changed.add((table, key));
  }

  /// Applies the writes to the database. If an other commit changed one of the same rows, gives `Fail` with
  /// `Conflict`, and the database does not change.
  Future<Checked<void>> commit() async => _database._commit(this);

  /// Drops the writes.
  Future<Checked<void>> rollback() async {
    _changed.clear();
    return Checked.ok;
  }
}
