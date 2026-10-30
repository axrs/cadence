import 'package:cadence_sql/cadence_sql.dart';
import 'package:test/test.dart';

import 'support/sql_files.dart';

/// Gives [statements] with the spaces made one, and with no `IF NOT EXISTS` and no `ALTER TABLE`.
List<String> _comparable(List<String> statements) => [
  for (final statement in statements)
    if (!statement.startsWith('ALTER TABLE'))
      statement.replaceAll(' IF NOT EXISTS', '').replaceAll(RegExp(r'\s+'), ' ').replaceAll('( ', '(').trim(),
];

void main() {
  // The `schema` lists go in a later version. Until then, the files and the lists must make the same tables.
  for (final (name, schema) in [
    ('cadence_idempotency.sql', PgIdempotencyStore.schema),
    ('cadence_outbox.sql', PgOutboxStore.schema),
    ('cadence_jobs.sql', PgJobStore.schema),
  ]) {
    test('$name makes the same table as the schema of its store', () {
      expect(_comparable(statementsOf(name)), _comparable(schema));
    });
  }
}
