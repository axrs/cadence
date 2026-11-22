import 'dart:io';

import 'package:cadence_sqlite/cadence_sqlite.dart';
import 'package:cadence_test/cadence_test.dart';

/// A [SqliteSessionStore] on a new database file in a temporary folder. [close] removes the folder.
final class SqliteSessionStoreUnderTest implements SessionStoreUnderTest {
  SqliteSessionStoreUnderTest._(this._dir, this._db) : store = SqliteSessionStore(_db);

  static Future<SqliteSessionStoreUnderTest> create() async {
    final dir = await Directory.systemTemp.createTemp('cadence_sqlite_sessions_');
    final db = (await SqliteDatabase.open('${dir.path}/app.db')).valueOrNull!;
    await db.writer.script(File('lib/sql/sqlite/cadence_sessions.sql').readAsStringSync());
    return SqliteSessionStoreUnderTest._(dir, db);
  }

  final Directory _dir;
  final SqliteDatabase _db;

  @override
  final SqliteSessionStore store;

  @override
  Future<void> close() async {
    await _db.close();
    await _dir.delete(recursive: true);
  }
}

void main() {
  runSessionStoreConformance('SqliteSessionStore', SqliteSessionStoreUnderTest.create);
}
