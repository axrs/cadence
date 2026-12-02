/// A SQLite database file with one write connection and read connections.
library;

import 'package:cadence_contract/cadence_contract.dart';

import 'sqlite_connection.dart';
import 'sqlite_write_queue.dart';

/// A SQLite database file, with one write connection and some read connections.
///
/// Each connection runs on its own isolate. The database uses the WAL journal, so a read does not wait for a write,
/// and a write does not wait for a read. SQLite lets only one connection write at a time. Thus the database has
/// only one write connection.
///
/// Keep one database in the root of the app, and close it when the app stops. The database is for one process.
/// Do not open the same file in two processes that write.
final class SqliteDatabase {
  SqliteDatabase._(this.path, this.writer, this.readers);

  /// The path of the database file.
  final String path;

  /// The only connection that can write.
  final SqliteConnection writer;

  /// The connections that only read. Each one runs on its own isolate.
  final List<SqliteConnection> readers;

  /// The queue of the transactions that wait for [writer].
  ///
  /// Do not run a statement on [writer] outside a transaction of `SqliteTx.begin`. It runs in the transaction that
  /// holds the write connection.
  final writeQueue = SqliteWriteQueue();

  /// The statements that each connection runs when it opens.
  ///
  /// The write connection also sets the WAL journal. `synchronous = NORMAL` is safe with WAL: a power loss can
  /// lose the last commits, but the file stays correct.
  static const writerSetup = [
    'PRAGMA journal_mode = WAL',
    'PRAGMA synchronous = NORMAL',
    'PRAGMA foreign_keys = ON',
  ];

  /// The statements that each read connection runs when it opens.
  static const readerSetup = ['PRAGMA foreign_keys = ON', 'PRAGMA query_only = ON'];

  /// Opens the database file at [path], with one write connection and [readers] read connections.
  ///
  /// If the file does not exist, the method makes it. A statement waits a maximum of [busyTimeout] for a lock.
  /// The [path] must be a file: an in-memory database cannot have more than one connection. If a connection does
  /// not open, the method closes the others, and the result is a `Fail`. This method does not throw.
  static Future<Checked<SqliteDatabase>> open(
    String path, {
    int readers = 2,
    Duration busyTimeout = const Duration(seconds: 5),
  }) async {
    if (_badArguments(path, readers) case final failed?) return failed;
    // Open the writer first. It makes the file and sets the WAL journal, which the readers then use.
    final writer = await SqliteConnection.open(path, name: 'writer', busyTimeout: busyTimeout, setup: writerSetup);
    return switch (writer) {
      Fail(:final issues) => Fail(issues),
      Pass(value: final opened) => _withReaders(path, opened, readers: readers, busyTimeout: busyTimeout),
    };
  }

  /// Gives a `Fail` if the [path] is a database in memory, or if there is no reader. Else gives `null`.
  static Fail<Never>? _badArguments(String path, int readers) {
    if (path.isEmpty || path == ':memory:' || path.contains('mode=memory')) {
      return Fail(
        Issues.single(Unexpected(ArgumentError.value(path, 'path', 'An in-memory database has one connection'))),
      );
    }
    if (readers < 1) return Fail(Issues.single(Unexpected(RangeError.range(readers, 1, null, 'readers'))));
    return null;
  }

  /// Opens the [readers] of the database at [path], and gives the database with the [writer].
  ///
  /// If a reader does not open, closes the writer and the other readers, and gives a `Fail`.
  static Future<Checked<SqliteDatabase>> _withReaders(
    String path,
    SqliteConnection writer, {
    required int readers,
    required Duration busyTimeout,
  }) async {
    final opened = await Future.wait([
      for (var index = 1; index <= readers; index++)
        SqliteConnection.open(
          path,
          name: 'reader $index',
          readOnly: true,
          busyTimeout: busyTimeout,
          setup: readerSetup,
        ),
    ]);
    switch (Checked.all(opened)) {
      case Pass(value: final connections):
        return Pass(SqliteDatabase._(path, writer, connections));
      case Fail(:final issues):
        await Future.wait([writer.close(), for (final reader in opened) ?reader.valueOrNull?.close()]);
        return Fail(issues);
    }
  }

  /// Runs one [sql] statement with the [parameters] on the read connection with the fewest statements that wait.
  ///
  /// The statement does not wait for a write. It sees the data of the last commit before it started. If the
  /// statement tries to write, or fails, the result is a `Fail`.
  Future<Checked<SqliteResult>> read(String sql, {List<Object?> parameters = const []}) {
    SqliteConnection? best;
    for (final reader in readers) {
      if (best == null || reader.pending < best.pending) best = reader;
    }
    return best?.execute(sql, parameters: parameters) ?? writer.execute(sql, parameters: parameters);
  }

  /// Closes each connection. Do not use the database after this call.
  Future<void> close() => Future.wait([writer.close(), for (final reader in readers) reader.close()]);

  @override
  String toString() => 'SqliteDatabase($path, ${readers.length} readers)';
}
