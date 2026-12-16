import 'dart:io';

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_doc_samples/runtimes/sqlite/portal_sessions.dart';
import 'package:cadence_doc_samples/runtimes/sqlite/shop_deps.dart';
import 'package:cadence_sqlite/cadence_sqlite.dart';
import 'package:test/test.dart';

/// The folder of the tables of `cadence_sqlite`, from the folder of this package.
const kTables = '../../packages/cadence_sqlite/lib/sql/sqlite';

void main() {
  late Directory dir;

  setUp(() async => dir = await Directory.systemTemp.createTemp('cadence_doc_sqlite_'));
  tearDown(() => dir.delete(recursive: true));

  test('openShop opens the file and builds the app with the SQLite stores', () async {
    final opened = await openShop('${dir.path}/shop.db', const []);
    expect(opened.isPass, isTrue);
    await opened.valueOrNull?.root.database.close();
  });

  test('buildPortal gives each request that writes the sessions in its transaction', () async {
    final database = (await SqliteDatabase.open('${dir.path}/portal.db')).valueOrNull!;
    addTearDown(database.close);
    await database.writer.script(File('$kTables/cadence_sessions.sql').readAsStringSync());
    final app = buildPortal(database, const []).valueOrNull!;
    final work = (await app.work!.begin(
      app.root,
      requestId: 'req_1',
      options: const WorkOptions(readOnly: false),
    )).valueOrNull!;
    final started = await work.deps.sessions.start('usr_1');
    expect(started.isPass, isTrue);
    expect('${work.deps.sessions.store}', contains('in the transaction'));
    expect((await work.commit()).isPass, isTrue);
    final found = await app.root.sessions.store.find(started.valueOrNull!.session.hash, now: DateTime.now());
    expect(found.valueOrNull?.subject, 'usr_1');
  });

  test('a work that writes adds an outbox entry in its transaction', () async {
    final database = (await SqliteDatabase.open('${dir.path}/shop.db')).valueOrNull!;
    addTearDown(database.close);
    for (final file in ['cadence_outbox.sql', 'cadence_idempotency.sql', 'cadence_jobs.sql']) {
      await database.writer.script(File('$kTables/$file').readAsStringSync());
    }
    final app = buildShopApp(database, const []).valueOrNull!;
    final work = (await app.work!.begin(
      app.root,
      requestId: 'req_1',
      options: const WorkOptions(readOnly: false),
    )).valueOrNull!;
    final added = await SqliteOutboxStore(work.deps.tx!).append([
      EffectEnvelope(
        effectId: const EffectId('eff_1'),
        type: 'ProductCreated',
        data: const <String, Object?>{'id': 'prd_1'},
        eager: false,
        requestId: const RequestId('req_1'),
        endpoint: 'CreateProduct',
        recordedAt: DateTime.utc(2026, 12, 11),
      ),
    ]);
    expect(added.isPass, isTrue);
    expect((await work.commit()).isPass, isTrue);
    final rows = await database.read('SELECT effect_id FROM cadence_outbox');
    expect(rows.valueOrNull?.rows, [
      {'effect_id': 'eff_1'},
    ]);
  });

  test('listProducts gives a page with a next cursor, and the filter selects the rows', () async {
    final database = (await SqliteDatabase.open('${dir.path}/shop.db')).valueOrNull!;
    addTearDown(database.close);
    final start = DateTime.utc(2026, 12, 11);
    await database.writer.script('''
CREATE TABLE products (product_id TEXT PRIMARY KEY, name TEXT NOT NULL, created_at INTEGER NOT NULL);
INSERT INTO products VALUES
  ('prd_1', 'Apple', ${start.microsecondsSinceEpoch}),
  ('prd_2', 'Apricot', ${start.add(const Duration(minutes: 1)).microsecondsSinceEpoch}),
  ('prd_3', 'Banana', ${start.add(const Duration(minutes: 2)).microsecondsSinceEpoch});''');
    final tx = (await SqliteTx.begin(
      database,
      const WorkOptions(readOnly: true),
      queueTimeout: const Duration(seconds: 1),
    )).valueOrNull!;
    const newest = [SortKey(ProductSort.createdAt, descending: true)];
    final page = (await listProducts(tx, const PageRequest(limit: 2, sort: newest), {})).valueOrNull!;
    expect([for (final product in page.items) product.id], ['prd_3', 'prd_2']);
    expect(page.next, isNotNull);
    final apples = await listProducts(tx, const PageRequest(limit: 5, sort: newest), {
      'name': const Filter([
        Condition(.prefix, ['Ap']),
      ]),
    });
    expect([for (final product in apples.valueOrNull?.items ?? const <Product>[]) product.id], ['prd_2', 'prd_1']);
    await tx.rollback();
  });
}
