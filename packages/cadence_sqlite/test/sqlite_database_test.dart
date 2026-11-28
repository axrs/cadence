import 'dart:async';
import 'dart:io';

import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_sqlite/cadence_sqlite.dart';
import 'package:test/test.dart';

/// The helpers of the tests.
abstract final class SqliteDatabaseTest {
  /// Gives the [SqliteError] of a `Fail`, or `null`.
  static SqliteError? errorOf(Checked<Object?> result) {
    if (result.issuesOrNull?.firstOrNull?.kind case Unexpected(:final SqliteError error)) return error;
    return null;
  }
}

void main() {
  late Directory dir;
  late SqliteDatabase db;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('cadence_sqlite_');
    db = (await SqliteDatabase.open('${dir.path}/app.db')).valueOrNull!;
    await db.writer.script('CREATE TABLE notes (id INTEGER PRIMARY KEY, text TEXT NOT NULL UNIQUE)');
  });

  tearDown(() async {
    await db.close();
    await dir.delete(recursive: true);
  });

  test('the writer sets the WAL journal, foreign keys and the busy timeout', () async {
    Future<Object?> pragma(SqliteConnection connection, String name) async =>
        (await connection.execute('PRAGMA $name')).valueOrNull?.rows.firstOrNull?.values.firstOrNull;
    expect(
      [
        await pragma(db.writer, 'journal_mode'),
        await pragma(db.writer, 'foreign_keys'),
        await pragma(db.writer, 'busy_timeout'),
        await pragma(db.readers.firstOrNull!, 'query_only'),
      ],
      ['wal', 1, 5000, 1],
    );
    expect(db.readers, hasLength(2));
  });

  test('a reader sees the commits of the writer, and gives the rows with their column names', () async {
    final insert = await db.writer.execute('INSERT INTO notes (text) VALUES (?), (?)', parameters: ['a', 'b']);
    expect((insert.valueOrNull?.updatedRows, insert.valueOrNull?.lastInsertRowId), (2, 2));
    final rows = (await db.read('SELECT id, text FROM notes ORDER BY id')).valueOrNull?.rows;
    expect(rows, [
      {'id': 1, 'text': 'a'},
      {'id': 2, 'text': 'b'},
    ]);
  });

  test('a read does not wait for an open write transaction, and sees the last commit', () async {
    await db.writer.execute('INSERT INTO notes (text) VALUES (?)', parameters: ['before']);
    await db.writer.script("BEGIN IMMEDIATE; INSERT INTO notes (text) VALUES ('during');");
    final watch = Stopwatch()..start();
    final rows = (await db.read('SELECT text FROM notes')).valueOrNull?.rows;
    expect(rows, [
      {'text': 'before'},
    ]);
    expect(watch.elapsed, lessThan(const Duration(seconds: 1)));
    await db.writer.script('COMMIT');
    expect((await db.read('SELECT count(*) AS n FROM notes')).valueOrNull?.rows, [
      {'n': 2},
    ]);
  });

  test('a slow statement does not block the isolate of the server', () async {
    var ticks = 0;
    final timer = Timer.periodic(const Duration(milliseconds: 5), (_) => ticks++);
    final slow = await db.read(
      'WITH RECURSIVE n(i) AS (SELECT 1 UNION ALL SELECT i + 1 FROM n WHERE i < 3000000) SELECT count(*) AS c FROM n',
    );
    timer.cancel();
    expect(slow.valueOrNull?.rows, [
      {'c': 3000000},
    ]);
    expect(ticks, greaterThan(1));
  });

  test('a failed statement gives a Fail with the codes of SQLite, and the connection continues', () async {
    await db.writer.execute('INSERT INTO notes (text) VALUES (?)', parameters: ['a']);
    final duplicate = await db.writer.execute('INSERT INTO notes (text) VALUES (?)', parameters: ['a']);
    final readOnly = await db.read('INSERT INTO notes (text) VALUES (?)', parameters: ['b']);
    final wrong = await db.writer.script('SELEC 1');
    expect(
      [
        SqliteDatabaseTest.errorOf(duplicate)?.extendedCode,
        SqliteDatabaseTest.errorOf(readOnly)?.code,
        SqliteDatabaseTest.errorOf(wrong)?.code,
      ],
      [2067, 8, 1],
    );
    expect((await db.writer.execute('SELECT 1 AS one')).valueOrNull?.rows, [
      {'one': 1},
    ]);
  });

  test('an in-memory path, no readers, or a file that cannot open gives a Fail', () async {
    final results = [
      await SqliteDatabase.open(':memory:'),
      await SqliteDatabase.open('${dir.path}/other.db', readers: 0),
      await SqliteDatabase.open('${dir.path}/missing/app.db'),
    ];
    expect(results.map((result) => result.isFail), everyElement(isTrue));
  });

  test('two close calls at the same time both complete', () async {
    final both = Future.wait([db.close(), db.close()]);
    await expectLater(both.timeout(const Duration(seconds: 10)), completes);
    expect(db.writer.closed, isTrue);
  });

  test('after close, a statement gives a Fail', () async {
    await db.close();
    expect((await db.writer.execute('SELECT 1')).isFail, isTrue);
    expect((db.writer.closed, db.readers.every((reader) => reader.closed)), (true, true));
  });
}
