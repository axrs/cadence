import 'package:cadence_sql/cadence_sql.dart';
import 'package:cadence_sql/testing.dart';
import 'package:postgres/postgres.dart' show Endpoint, SslMode;
import 'package:test/test.dart';

import '../example/example.dart';

void main() {
  test('the example app builds on a pool with no connection', () {
    final pool = PgPool.endpoint(
      Endpoint(host: 'localhost', database: 'notes'),
      sslMode: SslMode.disable,
    );
    expect(buildApp(pool).valueOrNull, isNotNull);
  });

  group('on Postgres', skip: skipWithoutRuntime, () {
    late PostgresContainer container;
    late PgPool pool;

    setUpAll(() async {
      container = await PostgresContainer.start();
      pool = PgPool.endpoint(container.endpoint, maxConnections: 2, sslMode: SslMode.disable);
      await migrate(pool);
      await pool.pool.execute("INSERT INTO notes VALUES ('nte_1'), ('nte_2')");
    });
    tearDownAll(() async {
      await pool.pool.close();
      await container.stop();
    });

    test('a request counts the notes in its own transaction', () async {
      expect(await countOf(buildApp(pool).valueOrNull!), '200 {"count":2}');
    });
  });
}
