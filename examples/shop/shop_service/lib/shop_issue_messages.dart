/// The messages of the issues of the shop service.
///
/// `buildShopApp` gives these messages to the `ReplyEncoder`. Thus each problem response has an English message for
/// each domain issue of the shop.
library;

import 'package:cadence_contract/cadence_contract.dart';
import 'package:shop_contracts/shop_contracts.dart';

/// The English messages of the shop. It adds a message for each domain kind of the shop.
///
/// Without a message, a domain kind gets the title of its status, for example "The request conflicts with the
/// current state".
final class ShopIssueMessages extends EnglishIssueMessages {
  /// Makes the messages.
  const ShopIssueMessages();

  @override
  String message(Issue issue) => switch (issue.kind) {
    SkuTaken(:final sku) => 'An other product has the SKU $sku',
    UnknownSupplier(:final supplierId) => 'The supplier $supplierId does not exist',
    SupplierInactive(:final supplierId) => 'The supplier $supplierId is not active',
    PublishRequiresImage() => 'A published product must have one image or more',
    SelfRefundForbidden() => 'A staff member cannot refund an order that they placed',
    OrderNotRefundable(:final orderStatus) => 'An order that is $orderStatus cannot be refunded',
    RefundWindowExpired(:final days) => 'The order was paid more than $days days ago',
    UnknownOrderLine(:final lineId) => 'The order has no line $lineId',
    RefundQuantityExceeded(:final refundable) => 'Only $refundable of this line can be refunded',
    RefundAmountExceeded(:final refundable) => 'Only ${refundable.amount} ${refundable.currency} can be refunded',
    CurrencyMismatch(:final expected) => 'The currency of the order is $expected',
    ClientUpgradeRequired(:final minimum) => 'Upgrade the app to version $minimum or later',
    // An issue has many kinds, and an app adds its own. The other kinds share one answer.
    // ignore: avoid-wildcard-cases-with-sealed-classes
    _ => super.message(issue),
  };
}
