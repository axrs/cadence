/// Tests `SqliteOrderStore` on a new SQLite file with the tables of `sqlite/migrations`.
library;

import 'dart:io';

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart' hide Endpoint;
import 'package:cadence_sqlite/cadence_sqlite.dart';
import 'package:shop_service/shop_service.dart';
import 'package:test/test.dart';

/// The order of the tests: `ord_1` of `localRoot`, paid at 2026-12-01 in microseconds.
const kOrder = '''
INSERT INTO orders (order_id, shop_id, placed_by, status, paid_at, currency, version, refunded_minor, chargeback,
  lines)
VALUES ('ord_1', 'shp_1', 'usr_buyer', 'delivered', 1796083200000000, 'AUD', 1, 0, 0,
  '[{"line_id": "lin_1", "quantity": 3, "unit_minor": 5000, "refunded_quantity": 0},
    {"line_id": "lin_2", "quantity": 1, "unit_minor": 2000, "refunded_quantity": 0}]');''';

void main() {
  late Directory dir;
  late SqliteDatabase database;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('shop_sqlite_orders_');
    database = (await SqliteDatabase.open('${dir.path}/shop.db')).valueOrNull!;
    for (final file in ['V1__products.sql', 'V2__orders.sql']) {
      await database.writer.script(File('sqlite/migrations/$file').readAsStringSync());
    }
    await database.writer.script(kOrder);
  });

  tearDown(() async {
    await database.close();
    await dir.delete(recursive: true);
  });

  /// Runs [body] on a store in a transaction that writes. If [commit] is true, commits the transaction.
  Future<T> inWork<T>(Future<T> Function(SqliteOrderStore store) body, {bool commit = true}) async {
    final tx = (await SqliteTx.begin(
      database,
      const WorkOptions(readOnly: false),
      queueTimeout: const Duration(seconds: 5),
    )).valueOrNull!;
    final result = await body(SqliteOrderStore(tx));
    await (commit ? tx.commit() : tx.rollback());
    return result;
  }

  /// A refund of one unit of the first line of [order].
  RefundDraft draftOf(Order order) => .new(
    order: order,
    plan: RefundPlan.ofLines([for (final line in order.lines.take(1)) RefundLinePlan(line, 1)], order.currency),
    approval: const AutoApproved(),
    reason: .damaged,
    restock: true,
    requestedBy: 'usr_agent',
    at: DateTime.utc(2026, 12, 9),
  );

  test('findInShop reads the order, and gives null for an order of an other shop', () async {
    final order = (await inWork((s) => s.findInShop('shp_1', 'ord_1'))).valueOrNull;
    expect((order?.paidAt, order?.hasOpenChargeback, order?.lines.length), (DateTime.utc(2026, 12), false, 2));
    expect((await inWork((s) => s.findInShop('shp_2', 'ord_1'))).valueOrNull, isNull);
  });

  test('recordRefund changes the order and adds the refund, and a stale version is PreconditionFailed', () async {
    final order = (await inWork((s) => s.findInShop('shp_1', 'ord_1'))).valueOrNull!;
    final refund = (await inWork((s) => s.recordRefund(draftOf(order)))).valueOrNull;
    expect((refund?.id, refund?.total.minor), ('rfd_1', 5000));
    final changed = (await inWork((s) => s.findInShop('shp_1', 'ord_1'))).valueOrNull;
    expect((changed?.version, changed?.refundedMinor, changed?.lines.firstOrNull?.refundedQuantity), (2, 5000, 1));
    final stale = await inWork((s) => s.recordRefund(draftOf(order)));
    expect(stale.issuesOrNull?.firstOrNull?.kind, isA<PreconditionFailed>());
    final rows = await database.read('SELECT refund_id, restock, created_at FROM refunds');
    expect(rows.valueOrNull?.rows, [
      {'refund_id': 'rfd_1', 'restock': 1, 'created_at': DateTime.utc(2026, 12, 9).microsecondsSinceEpoch},
    ]);
  });

  test('a rollback keeps the order and adds no refund', () async {
    final order = (await inWork((s) => s.findInShop('shp_1', 'ord_1'))).valueOrNull!;
    await inWork((s) => s.recordRefund(draftOf(order)), commit: false);
    expect((await inWork((s) => s.findInShop('shp_1', 'ord_1'))).valueOrNull?.version, 1);
    expect((await database.read('SELECT count(*) AS n FROM refunds')).valueOrNull?.rows, [
      {'n': 0},
    ]);
  });
}
