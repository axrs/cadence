/// The store of the orders and their refunds in Postgres.
///
/// `ShopDeps.boundPostgres` makes this store on the transaction of each request. It has the same behavior as
/// `MemoryOrderStore` in `order_store.dart`.
library;

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart' hide Endpoint;
import 'package:cadence_sql/cadence_sql.dart';
import 'package:postgres/postgres.dart';

import 'order.dart';
import 'order_store.dart';
import 'refund.dart';

/// An [OrderStore] on the tables `orders` and `refunds` of a Postgres database, in the transaction of a work.
final class PgOrderStore implements OrderStore {
  /// Makes the store on the transaction [tx]. If you give [work], the store calls `work.check()` before each call.
  PgOrderStore(this.tx, {Work<Object?>? work}) : _work = work;

  /// The transaction of the work.
  final PgTx tx;

  /// The work of the request. If it is not `null`, the store calls `work.check()` before each call.
  final Work<Object?>? _work;

  /// The statements that make the tables and the sequence of the refund ids, if they are not there.
  static const schema = [
    'CREATE SEQUENCE IF NOT EXISTS refund_ids',
    '''
CREATE TABLE IF NOT EXISTS orders (
  order_id text PRIMARY KEY,
  shop_id text NOT NULL,
  placed_by text NOT NULL,
  status text NOT NULL,
  paid_at timestamptz NOT NULL,
  currency text NOT NULL,
  version integer NOT NULL,
  refunded_minor bigint NOT NULL,
  chargeback boolean NOT NULL,
  lines jsonb NOT NULL
)''',
    '''
CREATE TABLE IF NOT EXISTS refunds (
  refund_id text PRIMARY KEY,
  order_id text NOT NULL REFERENCES orders,
  total_minor bigint NOT NULL,
  currency text NOT NULL,
  lines jsonb NOT NULL,
  reason text NOT NULL,
  note text,
  restock boolean NOT NULL,
  requested_by text NOT NULL,
  approval_reasons jsonb NOT NULL,
  created_at timestamptz NOT NULL
)''',
  ];

  /// The columns of an order that each read gives.
  static const _columns =
      'order_id, shop_id, placed_by, status, paid_at, currency, version, refunded_minor, chargeback, lines';

  /// The statement that keeps an order. It does nothing if the id is taken.
  static final insert = Sql.named('''
INSERT INTO orders ($_columns)
VALUES (@order_id, @shop_id, @placed_by, @status, @paid_at, @currency, @version, @refunded_minor, @chargeback,
  @lines:jsonb)
ON CONFLICT DO NOTHING''');

  /// Gives the order `@orderId` of the shop `@shopId`.
  static final _find = Sql.named('SELECT $_columns FROM orders WHERE order_id = @orderId AND shop_id = @shopId');

  /// Gives the next id of a refund, for example `rfd_3`.
  static final _next = Sql.named("SELECT 'rfd_' || nextval('refund_ids')");

  /// Replaces an order, only if its version is still `@version`.
  static final _update = Sql.named('''
UPDATE orders SET version = version + 1, refunded_minor = @refunded_minor, lines = @lines:jsonb
WHERE order_id = @order_id AND version = @version
RETURNING 1''');

  /// Adds a refund.
  static final _insertRefund = Sql.named('''
INSERT INTO refunds (refund_id, order_id, total_minor, currency, lines, reason, note, restock, requested_by,
  approval_reasons, created_at)
VALUES (@id, @orderId, @total, @currency, @lines:jsonb, @reason, @note::text, @restock, @requestedBy,
  @reasons:jsonb, @createdAt)''');

  @override
  Future<Checked<Order?>> findInShop(String shopId, String orderId) async {
    if (_work?.check() case Fail(:final issues)) return Fail(issues);
    final found = await tx.execute(_find, parameters: {'orderId': orderId, 'shopId': shopId});
    return found.map((rows) => rows.isEmpty ? null : orderOf(rows.single.toColumnMap()));
  }

  @override
  Future<Checked<Refund>> recordRefund(RefundDraft draft) async {
    if (_work?.check() case Fail(:final issues)) return Fail(issues);
    final next = orderRow(refundedOrder(draft));
    final updated = await tx.execute(
      _update,
      parameters: {
        'order_id': draft.order.id,
        'version': draft.order.version,
        'refunded_minor': next['refunded_minor'],
        'lines': next['lines'],
      },
    );
    switch (updated) {
      case Fail(:final issues):
        return Fail(issues);
      case Pass(value: final rows) when rows.isEmpty:
        return orderChanged();
      case Pass():
    }
    final String id;
    switch (await tx.execute(_next)) {
      case Fail(:final issues):
        return Fail(issues);
      case Pass(value: final rows):
        id = rows.single.single! as String;
    }
    final refund = draft.toRefund(id);
    final inserted = await tx.execute(
      _insertRefund,
      parameters: {
        'id': id,
        'orderId': refund.orderId,
        'total': refund.total.minor,
        'currency': refund.total.currency,
        'lines': [
          for (final (lineId, quantity, amount) in refund.lines)
            {'line_id': lineId, 'quantity': quantity, 'amount_minor': amount.minor},
        ],
        'reason': refund.reason.name,
        'note': refund.note,
        'restock': refund.restock,
        'requestedBy': refund.requestedBy,
        'reasons': [for (final reason in refund.approvalReasons) reason.name],
        'createdAt': refund.createdAt.toUtc(),
      },
    );
    return inserted.map((_) => refund);
  }
}
