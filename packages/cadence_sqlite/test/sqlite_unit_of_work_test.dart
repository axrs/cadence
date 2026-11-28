import 'dart:io';

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_sqlite/cadence_sqlite.dart';
import 'package:test/test.dart';

/// The options of the works of the tests.
abstract final class SqliteUnitOfWorkTest {
  /// A work that writes.
  static const write = WorkOptions(readOnly: false);

  /// A work that only reads, as the engine gives for `GET`.
  static const read = WorkOptions(readOnly: true);
}

const kWrite = SqliteUnitOfWorkTest.write;
const kRead = SqliteUnitOfWorkTest.read;

/// The request dependencies of the tests: the transaction of the request.
final class NotesDeps {
  const NotesDeps(this.tx);

  final SqliteTx tx;
}

void main() {
  late Directory dir;
  late SqliteDatabase db;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('cadence_sqlite_work_');
    db = (await SqliteDatabase.open('${dir.path}/app.db')).valueOrNull!;
    await db.writer.script('CREATE TABLE notes (id INTEGER PRIMARY KEY, text TEXT NOT NULL UNIQUE)');
  });

  tearDown(() async {
    await db.close();
    await dir.delete(recursive: true);
  });

  Future<SqliteTx> begin(WorkOptions options) async =>
      (await SqliteTx.begin(db, options, queueTimeout: const Duration(seconds: 5))).valueOrNull!;

  Future<int> count() async =>
      (await db.read('SELECT count(*) AS n FROM notes')).valueOrNull!.rows.singleOrNull?['n'] as int? ?? -1;

  test('a write commits, and a rollback discards its changes', () async {
    final first = await begin(kWrite);
    expect(first.writes, isTrue);
    expect((await first.execute('INSERT INTO notes (text) VALUES (?)', parameters: ['kept'])).isPass, isTrue);
    expect((await first.commit()).isPass, isTrue);
    final second = (await SqliteTx.begin(db, kWrite, queueTimeout: .zero)).valueOrNull!;
    await second.execute('INSERT INTO notes (text) VALUES (?)', parameters: ['gone']);
    expect((await second.rollback()).isPass, isTrue);
    expect((await db.read('SELECT text FROM notes')).valueOrNull?.rows, [
      {'text': 'kept'},
    ]);
    expect(db.writeQueue.held, isFalse);
  });

  test('a read-only work does not wait for an open write, and sees the last commit', () async {
    final writing = await begin(kWrite);
    await writing.execute('INSERT INTO notes (text) VALUES (?)', parameters: ['not yet']);
    final clock = Stopwatch()..start();
    final reading = await begin(kRead);
    expect(reading.writes, isFalse);
    final rows = await reading.execute('SELECT count(*) AS n FROM notes');
    expect(clock.elapsed, lessThan(const Duration(seconds: 1)));
    expect(rows.valueOrNull?.rows.singleOrNull, {'n': 0});
    expect((await reading.execute('INSERT INTO notes (text) VALUES (?)', parameters: ['x'])).isPass, isFalse);
    expect((await reading.commit()).isPass, isTrue);
    await writing.commit();
    expect(await count(), 1);
  });

  test('two writes go one after the other, in the order of their begin', () async {
    final first = await begin(kWrite);
    var secondBegun = false;
    final second = begin(kWrite).then((tx) {
      secondBegun = true;
      return tx;
    });
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect((secondBegun, db.writeQueue.waiting), (false, 1));
    await first.execute('INSERT INTO notes (text) VALUES (?)', parameters: ['first']);
    await first.commit();
    final next = await second;
    expect(secondBegun, isTrue);
    // The second write sees the commit of the first write.
    final rows = await next.execute('SELECT text FROM notes');
    expect(rows.valueOrNull?.rows, [
      {'text': 'first'},
    ]);
    await next.commit();
  });

  test('a write that waits longer than its limit gives Unavailable, and leaves the queue', () async {
    final held = await begin(kWrite);
    final clock = Stopwatch()..start();
    final late = await SqliteTx.begin(db, kWrite, queueTimeout: const Duration(milliseconds: 100));
    expect(
      late.issuesOrNull?.singleOrNull?.kind,
      isA<Unavailable>().having((u) => u.retryAfter, 'retryAfter', SqliteTx.retryAfter),
    );
    // The timeout of the work is shorter than the queue timeout. The deadline of the request gives it.
    final deadline = await SqliteTx.begin(
      db,
      const WorkOptions(readOnly: false, timeout: Duration(milliseconds: 50)),
      queueTimeout: const Duration(seconds: 30),
    );
    expect(deadline.issuesOrNull?.singleOrNull?.kind, isA<Unavailable>());
    expect(clock.elapsed, lessThan(const Duration(seconds: 2)));
    expect(db.writeQueue.waiting, 0);
    await held.commit();
    expect((await begin(kWrite)).writes, isTrue);
  });

  test('a failed statement makes the commit roll back, and frees the write connection', () async {
    final tx = await begin(kWrite);
    await tx.execute('INSERT INTO notes (text) VALUES (?)', parameters: ['same']);
    expect((await tx.execute('INSERT INTO notes (text) VALUES (?)', parameters: ['same'])).isPass, isFalse);
    expect((await tx.commit()).issuesOrNull?.singleOrNull?.kind, isA<Unexpected>());
    expect(await count(), 0);
    expect(db.writeQueue.held, isFalse);
    expect((await tx.execute('SELECT 1')).isPass, isFalse);
    expect((await tx.rollback()).isPass, isFalse);
  });

  test('SqliteUnitOfWork binds the transaction, and commits the work of a request that writes', () async {
    final unit = SqliteUnitOfWork<SqliteDatabase, NotesDeps>(
      database: (root) => root,
      bind: (root, tx, work) => NotesDeps(tx),
    );
    expect(unit.retry.attempts, 1);
    final work = (await unit.begin(db, requestId: 'req_1', options: kWrite)).valueOrNull!;
    await work.deps.tx.execute('INSERT INTO notes (text) VALUES (?)', parameters: ['from a request']);
    expect((await work.commit()).isPass, isTrue);
    expect(await count(), 1);
    final read = (await unit.begin(db, requestId: 'req_2', options: kRead)).valueOrNull!;
    expect(read.deps.tx.writes, isFalse);
    expect((await read.commit()).isPass, isTrue);
  });
}
