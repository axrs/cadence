@Timeout(Duration(minutes: 3))
library;

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart' hide Endpoint;
import 'package:cadence_sql/cadence_sql.dart';
import 'package:cadence_sql/testing.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:test/test.dart';

import 'support/sql_files.dart';

/// A [PgOperationStore] on one open transaction. [close] rolls the transaction back.
final class PgOperationStoreUnderTest implements OperationStoreUnderTest {
  PgOperationStoreUnderTest(this._tx) : store = PgOperationStore(_tx);

  final PgTx _tx;

  @override
  final PgOperationStore store;

  @override
  Future<void> close() async {
    if (!_tx.closed) await _tx.rollback();
  }
}

void main() {
  group('on Postgres', skip: skipWithoutRuntime, () {
    late PostgresContainer container;
    late PgPool pool;

    setUpAll(() async {
      container = await PostgresContainer.start();
      pool = PgPool.endpoint(container.endpoint, maxConnections: 4, sslMode: .disable);
      await applySqlFiles(pool, ['cadence_operations.sql']);
    });
    tearDownAll(() async {
      await pool.close();
      await container.stop();
    });
    setUp(() => pool.pool.execute('TRUNCATE cadence_operations'));

    Future<PgTx> begin() async => (await pool.begin(const WorkOptions())).valueOrNull!;

    runOperationStoreConformance('PgOperationStore', () async => PgOperationStoreUnderTest(await begin()));

    /// Gives the operation `op_1` that a new transaction sees.
    Future<StoredOperation?> seen() async {
      final tx = await begin();
      final found = (await PgOperationStore(tx).find('op_1')).valueOrNull;
      await tx.rollback();
      return found;
    }

    test('a pending operation is visible to an other transaction only after the commit', () async {
      final first = await begin();
      final pending = OperationStatus.pending('op_1', 'ExportOrders', DateTime.utc(2026, 12, 10));
      expect(
        await PgOperationStore(first).add(StoredOperation(pending, subject: 'usr_1', issuer: 'https://id.example')),
        isA<Pass<void>>(),
      );
      expect(await seen(), isNull);
      await first.commit();
      expect((await seen())?.subject, 'usr_1');
      expect((await seen())?.issuer, 'https://id.example');
    });
  });
}
