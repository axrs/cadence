/// The store of the orders and their refunds in SQLite.
///
/// `ShopDeps.boundSqlite` makes this store on the transaction of each request. It has the same behavior as
/// `InMemoryOrderStore` in `order_store.dart`.
library;

import 'dart:convert';

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart' hide Endpoint;
import 'package:cadence_sqlite/cadence_sqlite.dart';

import 'order.dart';
import 'order_store.dart';
import 'refund.dart';

/// An [OrderStore] on the tables `orders` and `refunds` of a SQLite database, in the transaction of a work.
///
/// The file `sqlite/migrations/V2__orders.sql` makes the tables.
final class SqliteOrderStore implements OrderStore {
  /// Makes the store on the transaction [tx]. If you give [work], the store calls `work.check()` before each call.
  const SqliteOrderStore(this.tx, {Work<Object?>? work}) : _work = work;

  /// The transaction of the work.
  final SqliteTx tx;

  /// The work of the request. If it is not `null`, the store calls `work.check()` before each call.
  final Work<Object?>? _work;

  /// The columns of an order that each read gives.
  static const _columns =
      'order_id, shop_id, placed_by, status, paid_at, currency, version, refunded_minor, chargeback, lines';

  static const _find = 'SELECT $_columns FROM orders WHERE order_id = ? AND shop_id = ?';

  /// Adds a row to the counter of the refund ids, and gives its number.
  static const _next = 'INSERT INTO refund_ids DEFAULT VALUES RETURNING n';

  /// Replaces an order, only if its version is still the version of the draft.
  static const _update = '''
UPDATE orders SET version = version + 1, refunded_minor = ?3, lines = ?4
WHERE order_id = ?1 AND version = ?2
RETURNING 1 AS updated''';

  static const _insertRefund = '''
INSERT INTO refunds (refund_id, order_id, total_minor, currency, lines, reason, note, restock, requested_by,
  approval_reasons, created_at)
VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)''';

  @override
  Future<Checked<Order?>> findInShop(String shopId, String orderId) async {
    if (_work?.check() case Fail(:final issues)) return Fail(issues);
    final found = await tx.execute(_find, parameters: [orderId, shopId]);
    return found.map(
      (result) => switch (result.rows.firstOrNull) {
        final row? => orderOf({
          ...row,
          'paid_at': DateTime.fromMicrosecondsSinceEpoch(row['paid_at'] as int? ?? 0, isUtc: true),
          'chargeback': row['chargeback'] == 1,
          'lines': jsonDecode(row['lines'] as String? ?? '[]'),
        }),
        null => null,
      },
    );
  }

  @override
  Future<Checked<Refund>> recordRefund(RefundDraft draft) async {
    if (_work?.check() case Fail(:final issues)) return Fail(issues);
    final next = orderRow(refundedOrder(draft));
    final updated = await tx.execute(
      _update,
      parameters: [
        draft.order.id,
        draft.order.version,
        next['refunded_minor'],
        jsonEncode(next['lines']),
      ],
    );
    switch (updated) {
      case Fail(:final issues):
        return Fail(issues);
      case Pass(:final value) when value.rows.isEmpty:
        return orderChanged();
      case Pass():
    }
    final String id;
    switch (await tx.execute(_next)) {
      case Fail(:final issues):
        return Fail(issues);
      case Pass(:final value):
        id = 'rfd_${value.rows.firstOrNull?['n'] ?? 0}';
    }
    final refund = draft.toRefund(id);
    final inserted = await tx.execute(
      _insertRefund,
      parameters: [
        id,
        refund.orderId,
        refund.total.minor,
        refund.total.currency,
        jsonEncode([
          for (final (lineId, quantity, amount) in refund.lines)
            {'line_id': lineId, 'quantity': quantity, 'amount_minor': amount.minor},
        ]),
        refund.reason.name,
        refund.note,
        if (refund.restock) 1 else 0,
        refund.requestedBy,
        jsonEncode([for (final reason in refund.approvalReasons) reason.name]),
        refund.createdAt.toUtc().microsecondsSinceEpoch,
      ],
    );
    return inserted.map((_) => refund);
  }

  @override
  String toString() => 'SqliteOrderStore($tx)';
}
