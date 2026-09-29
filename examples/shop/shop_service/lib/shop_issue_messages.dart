/// The messages of the issues of the shop service.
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
    _ => super.message(issue),
  };
}
