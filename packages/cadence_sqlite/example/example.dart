/// An example of `cadence_sqlite`: a database file with one write connection and read connections.
///
/// Run it with `dart run example/example.dart`. The example makes the file `notes.db` in a temporary directory.
library;

import 'dart:io';

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_sqlite/cadence_sqlite.dart';

Future<void> main() async {
  final dir = await Directory.systemTemp.createTemp('notes_');
  switch (await SqliteDatabase.open('${dir.path}/notes.db')) {
    case Fail(:final issues):
      stderr.writeln('The database did not open: $issues');
      exitCode = 1;
    case Pass(value: final db):
      await db.writer.script('CREATE TABLE notes (id INTEGER PRIMARY KEY, text TEXT NOT NULL)');
      // A work that writes waits for the write connection, and holds it until the commit.
      final tx = await SqliteTx.begin(db, const WorkOptions(readOnly: false), queueTimeout: const Duration(seconds: 5));
      if (tx case Pass(value: final write)) {
        await write.execute('INSERT INTO notes (text) VALUES (?)', parameters: ['Buy milk']);
        await write.commit();
      }
      final rows = await db.read('SELECT id, text FROM notes');
      stdout.writeln(rows.valueOrNull?.rows);
      await db.close();
  }
  await dir.delete(recursive: true);
}
