import 'dart:io';

import 'package:cadence_sql/cadence_sql.dart';

/// Gives the statements of the file [name] in `lib/sql/postgres`, with no comments.
///
/// A statement ends with a `;`. The tests run in the folder of the package.
List<String> statementsOf(String name) {
  final text = File('lib/sql/postgres/$name').readAsLinesSync().where((line) => !line.startsWith('--')).join('\n');
  return [
    for (final statement in text.split(';'))
      if (statement.trim().isNotEmpty) statement.trim(),
  ];
}

/// Runs each statement of the files [names] on [pool], in the sequence of the names.
Future<void> applySqlFiles(PgPool pool, List<String> names) async {
  for (final name in names) {
    for (final statement in statementsOf(name)) {
      await pool.pool.execute(statement);
    }
  }
}
