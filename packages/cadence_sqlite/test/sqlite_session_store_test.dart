import 'dart:io';

import 'package:cadence/cadence.dart';
import 'package:cadence_sqlite/cadence_sqlite.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:test/test.dart';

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

/// The table of version 0.3.0, which kept the times in milliseconds.
const kOldTable = '''
CREATE TABLE cadence_sessions (
  hash TEXT PRIMARY KEY, subject TEXT NOT NULL, data TEXT NOT NULL, created_at INTEGER NOT NULL,
  touched_at INTEGER NOT NULL, idle_ms INTEGER NOT NULL, expires_at INTEGER NOT NULL,
  idle_expires_at INTEGER NOT NULL
)''';

final kCreated = DateTime.utc(2026, 12, 13, 9, 0, 0, 1, 2);

Session session() => Session(
  hash: const SessionHash('h1'),
  subject: 'usr_1',
  createdAt: kCreated,
  touchedAt: kCreated,
  idle: const Duration(minutes: 30),
  expiresAt: kCreated.add(const Duration(days: 1)),
);

void main() {
  runSessionStoreConformance('SqliteSessionStore', SqliteSessionStoreUnderTest.create);

  group('times', () {
    late Directory dir;
    late SqliteDatabase db;

    setUp(() async {
      dir = await Directory.systemTemp.createTemp('cadence_sqlite_session_times_');
      db = (await SqliteDatabase.open('${dir.path}/app.db')).valueOrNull!;
    });

    tearDown(() async {
      await db.close();
      await dir.delete(recursive: true);
    });

    test('the table keeps each time and the idle time in microseconds', () async {
      await db.writer.script(File('lib/sql/sqlite/cadence_sessions.sql').readAsStringSync());
      expect(await SqliteSessionStore(db).create(session()), isPass());
      final row = (await db.read('SELECT created_at, idle_us FROM cadence_sessions')).valueOrNull!.rows.single;
      expect(row, {'created_at': kCreated.microsecondsSinceEpoch, 'idle_us': 30 * 60 * 1000000});
      final found = (await SqliteSessionStore(db).find(const SessionHash('h1'), now: kCreated)).valueOrNull!;
      expect((found.createdAt, found.idle), (kCreated, const Duration(minutes: 30)));
    });

    test('the migration changes a table of 0.1.15 to microseconds, and the store reads its rows', () async {
      await db.writer.script(kOldTable);
      final ms = DateTime.utc(2026, 12, 13, 9).millisecondsSinceEpoch;
      const day = 24 * 60 * 60 * 1000;
      const idle = 30 * 60 * 1000;
      final row = ['h1', 'usr_1', '{"cart":1}', ms, idle, ms + day, ms + idle];
      await db.writer.execute('INSERT INTO cadence_sessions VALUES (?1, ?2, ?3, ?4, ?4, ?5, ?6, ?7)', parameters: row);
      await db.writer.script(File('lib/sql/sqlite/cadence_sessions_microseconds.sql').readAsStringSync());
      final now = DateTime.utc(2026, 12, 13, 9, 10);
      final found = (await SqliteSessionStore(db).find(const SessionHash('h1'), now: now)).valueOrNull!;
      expect(found.createdAt, DateTime.utc(2026, 12, 13, 9));
      expect(found.expiresAt, DateTime.utc(2026, 12, 14, 9));
      expect(found.idle, const Duration(minutes: 30));
      expect(found.data, {'cart': 1});
      expect((await SqliteSessionStore(db).touch(const SessionHash('h1'), now: now)).valueOrNull, isTrue);
    });
  });
}
