import 'package:test/test.dart';

import 'support/sql_files.dart';

void main() {
  // The tests of the stores apply the files to Postgres. This test checks only the form of each file.
  for (final (name, table) in [
    ('cadence_idempotency.sql', 'cadence_idempotency'),
    ('cadence_outbox.sql', 'cadence_outbox'),
    ('cadence_jobs.sql', 'cadence_jobs'),
    ('cadence_operations.sql', 'cadence_operations'),
    ('cadence_webhook_subscriptions.sql', 'cadence_webhook_subscriptions'),
    ('cadence_webhook_attempts.sql', 'cadence_webhook_attempts'),
    ('cadence_sessions.sql', 'cadence_sessions'),
  ]) {
    test('$name makes the table $table, with no statement that changes or drops a table', () {
      final statements = statementsOf(name);
      expect(statements.firstOrNull, startsWith('CREATE TABLE $table ('));
      expect(statements.where((statement) => statement.startsWith(RegExp('ALTER|DROP'))), isEmpty);
      expect(statements.skip(1), everyElement(matches(RegExp(r'^CREATE (UNIQUE )?INDEX '))));
    });
  }
}
