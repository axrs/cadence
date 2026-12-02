/// One SQLite connection on its own isolate.
library;

import 'dart:async';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:cadence_contract/cadence_contract.dart';
import 'package:sqlite3/sqlite3.dart';

/// One SQLite connection. It runs on its own isolate, so a statement does not block the isolate of the server.
///
/// The statements run one after the other, in the order of the calls. Make the connections with
/// `SqliteDatabase.open`. A method of this class does not throw.
final class SqliteConnection {
  SqliteConnection._({
    required this.name,
    required SendPort commands,
    required RawReceivePort replies,
    required Isolate isolate,
  }) : _commands = commands,
       _replies = replies,
       _isolate = isolate;

  /// The name of the connection in the logs and in the errors, for example `writer` or `reader 1`.
  final String name;

  final SendPort _commands;
  final RawReceivePort _replies;
  final Isolate _isolate;
  final _waiting = <int, Completer<Object?>>{};
  var _next = 0;
  var _closed = false;

  /// The number of statements that wait for this connection, or that run now.
  int get pending => _waiting.length;

  /// Whether [close] was called, or the isolate of the connection stopped.
  bool get closed => _closed;

  /// Opens the database file at [path] on a new isolate, and runs each statement of [setup] on it.
  ///
  /// If [readOnly] is `true`, the connection cannot write. A statement waits a maximum of [busyTimeout] for a lock
  /// of another connection. If the file cannot open, or a statement of [setup] fails, the result is a `Fail`.
  static Future<Checked<SqliteConnection>> open(
    String path, {
    required String name,
    bool readOnly = false,
    Duration busyTimeout = const Duration(seconds: 5),
    List<String> setup = const [],
  }) async {
    final inbox = _Inbox();
    final replies = RawReceivePort(inbox.receive, 'cadence_sqlite $name');
    final start = _Start(replies.sendPort, path, readOnly: readOnly, busyTimeout: busyTimeout, setup: setup);
    switch (await _spawn(start, name: name)) {
      case Fail(:final issues):
        replies.close();
        return Fail(issues);
      case Pass(value: final isolate):
        return _connected(name, (inbox: inbox, replies: replies, isolate: isolate), await inbox.first.future);
    }
  }

  /// Starts the isolate of the connection [name] with the [start] values.
  static Future<Checked<Isolate>> _spawn(_Start start, {required String name}) async {
    try {
      return Pass(
        await Isolate.spawn(_serve, start, debugName: 'cadence_sqlite $name', onExit: start.replies),
      );
    } on Object catch (error, stackTrace) {
      return Fail(Issues.single(Unexpected(error, stackTrace)));
    }
  }

  /// Gives the connection [name] of the [parts] after the first [message] of its isolate.
  ///
  /// The message is the port of the commands if the database opened. Else, closes the port of the replies, and
  /// gives a `Fail`.
  static Checked<SqliteConnection> _connected(
    String name,
    ({_Inbox inbox, RawReceivePort replies, Isolate isolate}) parts,
    Object? message,
  ) {
    final (:inbox, :replies, :isolate) = parts;
    switch (message) {
      case final SendPort commands:
        final opened = SqliteConnection._(name: name, commands: commands, replies: replies, isolate: isolate);
        inbox.target = opened;
        return Pass(opened);
      case final SqliteError error:
        replies.close();
        return Fail(Issues.single(Unexpected(error)));
      default:
        replies.close();
        return Fail(Issues.single(Unexpected(StateError('The isolate of "$name" stopped before it opened.'))));
    }
  }

  /// Runs one [sql] statement with the [parameters], and gives its rows.
  ///
  /// A parameter is `null`, an `int`, a `double`, a `String`, a `bool` or a `Uint8List`. If the statement fails,
  /// the result is a `Fail` with `Unexpected` and a [SqliteError].
  Future<Checked<SqliteResult>> execute(String sql, {List<Object?> parameters = const []}) async =>
      switch (await _send(.select, sql, parameters)) {
        Fail(:final issues) => Fail(issues),
        Pass(:final value) => Pass(value! as SqliteResult),
      };

  /// Runs each statement of the [sql] script, with no parameters and no rows. Use it for a schema file.
  ///
  /// If a statement fails, the result is a `Fail`, and the next statements do not run.
  Future<Checked<void>> script(String sql) async => switch (await _send(.script, sql, const [])) {
    Fail(:final issues) => Fail(issues),
    Pass() => Checked.ok,
  };

  /// Closes the connection and stops its isolate. The statements that wait get a `Fail`.
  ///
  /// Each call gives the same future. Thus each caller waits until the isolate stops.
  Future<void> close() => _closing ??= _close();

  /// The future of the first [close] call, or `null` before it.
  Future<void>? _closing;

  Future<void> _close() async {
    if (_closed) return;
    final done = Completer<Object?>();
    _waiting[-1] = done;
    _commands.send(const _Close());
    await done.future;
  }

  Future<Checked<Object?>> _send(_Command command, String sql, List<Object?> parameters) {
    if (_closed) {
      return Future.value(Fail(Issues.single(Unexpected(StateError('The connection "$name" is closed.')))));
    }
    final id = _next++;
    final reply = Completer<Object?>();
    _waiting[id] = reply;
    _commands.send(_Statement(id: id, command: command, sql: sql, parameters: parameters));
    return reply.future.then(
      (value) => switch (value) {
        final SqliteError error => Fail(Issues.single(Unexpected(error))),
        _ => Pass(value),
      },
    );
  }

  void _reply(Object? message) {
    switch (message) {
      case _Reply(:final id, :final value):
        _waiting.remove(id)?.complete(value);
      case null:
        // The isolate stopped: after `close`, or after an error.
        _closed = true;
        _replies.close();
        _isolate.kill();
        final error = SqliteError('The connection "$name" is closed.');
        final closing = _waiting.remove(-1);
        for (final reply in _waiting.values) {
          reply.complete(error);
        }
        _waiting.clear();
        closing?.complete();
    }
  }

  @override
  String toString() => 'SqliteConnection($name)';
}

/// The result of one statement.
final class SqliteResult {
  /// Makes the result.
  const SqliteResult({this.rows = const [], this.updatedRows = 0, this.lastInsertRowId = 0});

  /// The rows, with the column names as keys. A statement that gives no rows has an empty list.
  final List<Map<String, Object?>> rows;

  /// The number of rows that the statement changed, if it was an `INSERT`, an `UPDATE` or a `DELETE`.
  final int updatedRows;

  /// The row id of the last row that the connection added.
  final int lastInsertRowId;

  @override
  String toString() => 'SqliteResult(${rows.length} rows, $updatedRows changed)';
}

/// An error of SQLite, which a statement gives in a `Fail` with `Unexpected`.
final class SqliteError implements Exception {
  /// Makes the error with the [message], and the result codes of SQLite.
  const SqliteError(this.message, {this.code, this.extendedCode, this.sql});

  /// The message of SQLite.
  final String message;

  /// The primary result code of SQLite, for example 5 for `SQLITE_BUSY`, or `null`.
  final int? code;

  /// The extended result code of SQLite, for example 2067 for `SQLITE_CONSTRAINT_UNIQUE`, or `null`.
  final int? extendedCode;

  /// The statement that failed, or `null`.
  final String? sql;

  @override
  String toString() => 'SqliteError(${code ?? '-'}): $message';
}

enum _Command { select, script }

/// Gives the messages of the isolate to the connection. The first message opens the connection.
final class _Inbox {
  final first = Completer<Object?>();
  SqliteConnection? target;

  void receive(Object? message) {
    if (first.isCompleted) {
      target?._reply(message);
    } else {
      first.complete(message);
    }
  }
}

final class _Reply {
  const _Reply(this.id, this.value);

  final int id;
  final Object? value;
}

final class _Start {
  const _Start(this.replies, this.path, {required this.readOnly, required this.busyTimeout, required this.setup});

  final SendPort replies;
  final String path;
  final bool readOnly;
  final Duration busyTimeout;
  final List<String> setup;
}

final class _Statement {
  const _Statement({required this.id, required this.command, required this.sql, required this.parameters});

  final int id;
  final _Command command;
  final String sql;
  final List<Object?> parameters;
}

final class _Close {
  const _Close();
}

/// Opens the database of the [start] values, and runs the statements of its setup.
///
/// This function can throw a `SqliteException`.
Database _openDatabase(_Start start) {
  final db = sqlite3.open(start.path, mode: start.readOnly ? .readOnly : .readWriteCreate);
  db.execute('PRAGMA busy_timeout = ${start.busyTimeout.inMilliseconds}');
  for (final statement in start.setup) {
    db.execute(statement);
  }
  return db;
}

/// The loop of the isolate of one connection.
void _serve(_Start start) {
  final Database db;
  try {
    db = _openDatabase(start);
  } on SqliteException catch (error) {
    start.replies.send(_error(error));
    return;
  }
  final commands = RawReceivePort();
  commands.handler = (Object? message) {
    switch (message) {
      case final _Statement statement:
        start.replies.send(_Reply(statement.id, _run(db, statement)));
      case _Close():
        db.close();
        commands.close();
    }
  };
  start.replies.send(commands.sendPort);
}

Object _run(Database db, _Statement statement) {
  try {
    switch (statement.command) {
      case .script:
        db.execute(statement.sql);
        return const SqliteResult();
      case .select:
        return _select(db, statement);
    }
  } on SqliteException catch (error) {
    return _error(error, sql: statement.sql);
  } on Object catch (error) {
    return SqliteError('$error', sql: statement.sql);
  }
}

/// Runs the `SELECT` [statement] on the [db], and gives its rows with the counts of the database.
///
/// This function can throw a `SqliteException`.
SqliteResult _select(Database db, _Statement statement) {
  final rows = db.select(statement.sql, statement.parameters);
  return SqliteResult(
    rows: [
      for (final row in rows)
        {for (final (index, column) in rows.columnNames.indexed) column: _value(row.columnAt(index))},
    ],
    updatedRows: db.updatedRows,
    lastInsertRowId: db.lastInsertRowId,
  );
}

/// Changes a value of SQLite into a value that another isolate can get.
Object? _value(Object? value) => value is List<int> && value is! Uint8List ? Uint8List.fromList(value) : value;

SqliteError _error(SqliteException error, {String? sql}) => .new(
  error.message,
  code: error.resultCode,
  extendedCode: error.extendedResultCode,
  sql: sql ?? error.causingStatement,
);
