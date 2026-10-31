/// An example of `cadence_sqlite`: a database file with one write connection and read connections.
///
/// Run it with `dart run example/example.dart`. The example makes the file `notes.db` in a temporary directory.
library;

import 'dart:io';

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
      await db.writer.execute('INSERT INTO notes (text) VALUES (?)', ['Buy milk']);
      final rows = await db.read('SELECT id, text FROM notes');
      stdout.writeln(rows.valueOrNull?.rows);
      await db.close();
  }
  await dir.delete(recursive: true);
}
