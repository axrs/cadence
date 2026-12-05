@Timeout(Duration(minutes: 3))
library;

import 'package:cadence/cadence.dart';
import 'package:cadence_sql/cadence_sql.dart';
import 'package:cadence_sql/testing.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:test/test.dart';

import 'support/sql_files.dart';

/// A [PgSessionStore] on an empty table. [close] empties the table again.
final class PgSessionStoreUnderTest implements SessionStoreUnderTest {
  PgSessionStoreUnderTest(this._pool) : store = PgSessionStore(_pool);

  final PgPool _pool;

  @override
  final PgSessionStore store;

  @override
  Future<void> close() => _pool.pool.execute('TRUNCATE cadence_sessions');
}

void main() {
  group('on Postgres', skip: skipWithoutRuntime, () {
    late PgContainer container;
    late PgPool pool;

    setUpAll(() async {
      container = await PgContainer.start();
      pool = PgPool.endpoint(container.endpoint, maxConnections: 4, sslMode: .disable);
      await applySqlFiles(pool, ['cadence_sessions.sql']);
    });
    tearDownAll(() async {
      await pool.close();
      await container.stop();
    });

    runSessionStoreConformance('PgSessionStore', () async => PgSessionStoreUnderTest(pool));

    test('a statement that fails gives UpstreamFailed, and does not throw', () async {
      await pool.pool.execute('ALTER TABLE cadence_sessions RENAME TO cadence_sessions_moved');
      addTearDown(() => pool.pool.execute('ALTER TABLE cadence_sessions_moved RENAME TO cadence_sessions'));
      final result = await PgSessionStore(pool).find(const SessionHash('h'), now: DateTime.utc(2026, 12, 13));
      expect(result.issuesOrNull?.first.code, 'cadence.upstream_failed');
    });
  });
}
