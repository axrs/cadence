/// The internal model of an order, for refunds.
///
/// The rules of `refund_rules.dart` read an order. The order keeps the quantity of each line that a refund took.
library;

import '../products/product.dart' show Money;

/// The state of an order.
enum OrderStatus {
  /// The customer did not pay yet.
  pending,

  /// The customer paid.
  paid,

  /// The shop sent the goods.
  shipped,

  /// The customer has the goods.
  delivered,

  /// The order is cancelled.
  cancelled,

  /// All of the order is refunded.
  refunded;

  /// Whether a refund of the order is possible in this state.
  bool get isRefundable => this == paid || this == shipped || this == delivered;
}

/// A line of an order.
final class OrderLine {
  /// Makes the line.
  const OrderLine({required this.id, required this.quantity, required this.unitPrice, this.refundedQuantity = 0});

  /// The id of the line, for example `lin_1`.
  final String id;

  /// The quantity that the customer bought.
  final int quantity;

  /// The price of one item.
  final Money unitPrice;

  /// The quantity that earlier refunds included.
  final int refundedQuantity;

  /// The quantity that is still refundable.
  int get refundableQuantity => quantity - refundedQuantity;

  /// The amount of [count] items.
  Money amountOf(int count) => Money.minor(unitPrice.minor * count, unitPrice.currency);
}

/// An order of a shop.
final class Order {
  /// Makes the order.
  const Order({
    required this.id,
    required this.shopId,
    required this.placedBy,
    required this.status,
    required this.paidAt,
    required this.currency,
    required this.lines,
    required this.version,
    this.refundedMinor = 0,
    this.hasOpenChargeback = false,
  });

  /// The id of the order, for example `ord_1`.
  final String id;

  /// The id of the shop of the order.
  final String shopId;

  /// The id of the user who placed the order. A staff member can also be a customer.
  final String placedBy;

  /// The state of the order.
  final OrderStatus status;

  /// The time of the payment.
  final DateTime paidAt;

  /// The ISO 4217 currency code of the order.
  final String currency;

  /// The lines of the order.
  final List<OrderLine> lines;

  /// The version of the order. Each change adds one. The ETag of the order contains it.
  final int version;

  /// The amount that earlier refunds included, in minor units.
  final int refundedMinor;

  /// Whether the order has a chargeback that is open.
  final bool hasOpenChargeback;

  /// Gives the line with the [id], or `null`.
  OrderLine? lineById(String id) {
    for (final line in lines) {
      if (line.id == id) return line;
    }
    return null;
  }

  /// The amount of the order that is still refundable.
  Money get refundableTotal => Money.minor(
    lines.fold(0, (total, line) => total + line.unitPrice.minor * line.quantity) - refundedMinor,
    currency,
  );
}
