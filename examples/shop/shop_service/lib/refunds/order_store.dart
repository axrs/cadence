/// The store of the orders and their refunds.
///
/// `CreateRefundHandler` reads an order and records a refund on it. `PgOrderStore` in `pg_order_store.dart` is the
/// same store on Postgres.
library;

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';

import '../memory_database.dart' show MemoryRows;
import '../memory_guard.dart';
import '../products/product.dart' show Money;
import 'order.dart';
import 'refund.dart';

/// The orders of the shops, and their refunds.
abstract interface class OrderStore {
  /// Gives the order [orderId] of the shop [shopId], or `null`. An order of an other shop is `null` too.
  Future<Checked<Order?>> findInShop(String shopId, String orderId);

  /// Keeps the refund of the [draft], in the transaction of the request.
  ///
  /// The store does these steps together:
  ///
  /// 1. Adds one to the version of the order, if it is still the version of `draft.order`. Else the result is a
  ///    `Fail` with `PreconditionFailed`, and the response is `412`.
  /// 2. Adds the quantities of the refund to the refunded quantities of the lines, and the total to the refunded
  ///    amount of the order.
  /// 3. Adds the refund with a new id.
  Future<Checked<Refund>> recordRefund(RefundDraft draft);
}

/// Gives the order of the [row]. The keys of the row are the names of the columns.
Order orderOf(Map<String, Object?> row) => Order(
  id: row['order_id']! as String,
  shopId: row['shop_id']! as String,
  placedBy: row['placed_by']! as String,
  status: OrderStatus.values.byName(row['status']! as String),
  paidAt: (row['paid_at']! as DateTime).toUtc(),
  currency: row['currency']! as String,
  version: row['version']! as int,
  refundedMinor: row['refunded_minor']! as int,
  hasOpenChargeback: row['chargeback']! as bool,
  lines: [
    for (final line in (row['lines']! as List<Object?>).cast<Map<String, Object?>>())
      OrderLine(
        id: line['line_id']! as String,
        quantity: line['quantity']! as int,
        unitPrice: Money.minor(line['unit_minor']! as int, row['currency']! as String),
        refundedQuantity: line['refunded_quantity']! as int,
      ),
  ],
);

/// Gives the row of the [order]. The lines are a list of JSON objects.
Map<String, Object?> orderRow(Order order) => {
  'order_id': order.id,
  'shop_id': order.shopId,
  'placed_by': order.placedBy,
  'status': order.status.name,
  'paid_at': order.paidAt.toUtc(),
  'currency': order.currency,
  'version': order.version,
  'refunded_minor': order.refundedMinor,
  'chargeback': order.hasOpenChargeback,
  'lines': [
    for (final line in order.lines)
      {
        'line_id': line.id,
        'quantity': line.quantity,
        'unit_minor': line.unitPrice.minor,
        'refunded_quantity': line.refundedQuantity,
      },
  ],
};

/// Gives the order of the [draft] after its refund: the next version, and the new refunded quantities.
Order refundedOrder(RefundDraft draft) {
  final order = draft.order;
  final quantities = <String, int>{};
  for (final line in draft.plan.lines) {
    quantities[line.line.id] = (quantities[line.line.id] ?? 0) + line.quantity;
  }
  // The order is refunded when no money is left to refund.
  final refunded = order.refundableTotal.minor - draft.plan.total.minor <= 0;
  return Order(
    id: order.id,
    shopId: order.shopId,
    placedBy: order.placedBy,
    status: refunded ? OrderStatus.refunded : order.status,
    paidAt: order.paidAt,
    currency: order.currency,
    version: order.version + 1,
    refundedMinor: order.refundedMinor + draft.plan.total.minor,
    hasOpenChargeback: order.hasOpenChargeback,
    lines: [
      for (final line in order.lines)
        OrderLine(
          id: line.id,
          quantity: line.quantity,
          unitPrice: line.unitPrice,
          refundedQuantity: line.refundedQuantity + (quantities[line.id] ?? 0),
        ),
    ],
  );
}

/// The `412` of a refund whose order changed after the load.
Fail<Never> orderChanged() => Fail(Issues.single(const PreconditionFailed('If-Match')));

/// An [OrderStore] on the rows of a database in memory.
final class InMemoryOrderStore implements OrderStore {
  /// Makes the store on the rows of the [orders] and the [refunds].
  ///
  /// If you give [work], the store calls `work.check()` before each call. The [guard] and the [refundGuard] of a
  /// transaction refuse a call after the deadline, and a write in a read-only transaction.
  InMemoryOrderStore.on(this.orders, this.refunds, {Work<Object?>? work, MemoryGuard? guard, MemoryGuard? refundGuard})
    : _work = work,
      _guard = guard,
      _refundGuard = refundGuard;

  /// The rows of the orders, by id.
  final MemoryRows orders;

  /// The rows of the refunds, by id.
  final MemoryRows refunds;

  /// The work of the request. If it is not `null`, the store calls `work.check()` before each call.
  final Work<Object?>? _work;

  /// The guard of the table of the orders.
  final MemoryGuard? _guard;

  /// The guard of the table of the refunds.
  final MemoryGuard? _refundGuard;

  /// Adds the [order] or replaces it.
  void put(Order order) => orders[order.id] = orderRow(order);

  /// The refunds, as the id and the row.
  Map<String, Map<String, Object?>> get refundRows => Map.unmodifiable(refunds);

  /// Calls `work.check()` and the [guard] (or the guard of the orders). Gives the first `Fail`, or `Checked.ok`.
  Checked<void> _check({required bool write, String? row, MemoryGuard? guard}) {
    for (final check in [_work?.check(), (guard ?? _guard)?.call(write: write, row: row)]) {
      if (check case Fail(:final issues)) return Fail(issues);
    }
    return .ok;
  }

  @override
  Future<Checked<Order?>> findInShop(String shopId, String orderId) async {
    if (_check(write: false, row: orderId) case Fail(:final issues)) return Fail(issues);
    return switch (orders[orderId]) {
      final row? when row['shop_id'] == shopId => Pass(orderOf(row)),
      _ => const Pass(null),
    };
  }

  @override
  Future<Checked<Refund>> recordRefund(RefundDraft draft) async {
    final order = draft.order;
    if (_check(write: true, row: order.id) case Fail(:final issues)) return Fail(issues);
    final id = 'rfd_${refunds.length + 1}';
    if (_check(write: true, row: id, guard: _refundGuard) case Fail(:final issues)) return Fail(issues);
    if (orders[order.id]?['version'] != order.version) return orderChanged();
    final refund = draft.toRefund(id);
    // Each write puts a new map. The transaction finds the changed rows by the identity of the maps.
    orders[order.id] = orderRow(refundedOrder(draft));
    refunds[id] = {
      'refund_id': id,
      'order_id': refund.orderId,
      'total_minor': refund.total.minor,
      'requested_by': refund.requestedBy,
      'pending_approval': refund.pendingApproval,
      'reason': refund.reason.name,
    };
    return Pass(refund);
  }
}
