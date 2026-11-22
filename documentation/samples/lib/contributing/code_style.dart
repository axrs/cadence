/// The samples of the page about the code style.
library;

import 'package:cadence_contract/cadence_contract.dart';

/// The largest quantity of one order line.
const maxQuantity = 99;

/// One line of an order: a product and a quantity.
final class OrderLine {
  /// Makes the line for [quantity] items of the product [sku].
  const OrderLine(this.sku, this.quantity);

  /// The code of the product.
  final String sku;

  /// The number of items.
  final int quantity;
}

// #docregion steps
/// Reads an order line from the decoded [json] of a request. The product must be in the [catalogue].
///
/// Gives a `Fail` with the issue of the first step that fails. This function does not throw.
Checked<OrderLine> readOrderLine(Set<String> catalogue, Object? json) =>
    _toLine(json).andThen((line) => _checkSku(catalogue, line)).andThen(_checkQuantity);
// #enddocregion steps

// #docregion pattern
Checked<OrderLine> _toLine(Object? json) => switch (json) {
  {'sku': final String sku, 'quantity': final int quantity} => Pass(OrderLine(sku, quantity)),
  _ => Fail(Issues.single(const Required(), at: IssuePath.body)),
};
// #enddocregion pattern

Checked<OrderLine> _checkSku(Set<String> catalogue, OrderLine line) =>
    catalogue.contains(line.sku) ? Pass(line) : Fail(Issues.single(NotFound('product', line.sku)));

// #docregion guard
Checked<OrderLine> _checkQuantity(OrderLine line) {
  if (line.quantity < 1) return _badQuantity(const TooSmall(Bound(measure: .value, limit: 1)));
  if (line.quantity > maxQuantity) return _badQuantity(const TooLarge(Bound(measure: .value, limit: maxQuantity)));
  return Pass(line);
}
// #enddocregion guard

Checked<OrderLine> _badQuantity(IssueKind kind) => Fail(Issues.single(kind, at: IssuePath.body / 'quantity'));

// #docregion sealed
/// The stock of a product. Each case has only its own data.
sealed class Stock {
  /// Makes the stock.
  const Stock();
}

/// The product is in stock.
final class InStock extends Stock {
  /// Makes the stock of [count] items.
  const InStock(this.count);

  /// The number of items in stock. It is more than 0.
  final int count;
}

/// The product is sold out.
final class SoldOut extends Stock {
  /// Makes the stock of a product that is sold out.
  const SoldOut();
}

/// Gives a text for the [stock]. The `switch` has a case for each type of [Stock].
String describeStock(Stock stock) => switch (stock) {
  InStock(:final count) => '$count in stock',
  SoldOut() => 'sold out',
};
// #enddocregion sealed

// #docregion expression
/// Gives the headers of the response for the [line]. The header `etag` is there only if the [etag] is not `null`.
Map<String, String> lineHeaders(OrderLine line, {String? etag}) => {
  'content-type': 'application/json',
  'x-quantity': '${line.quantity}',
  'etag': ?etag,
};
// #enddocregion expression
