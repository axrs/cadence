/// The public contracts of the shop service. Server code and client code can use them.
///
/// Do not import `shop_service` here.
library;

export 'client_version.dart';
export 'products/create_product.dart';
export 'products/delete_product.dart';
export 'products/export_products.dart';
export 'products/get_product.dart';
export 'products/list_products.dart';
export 'products/outgoing_money.dart';
export 'products/outgoing_product.dart';
export 'products/product_created.dart';
export 'products/search_products.dart';
export 'products/update_product.dart';
export 'refunds/create_refund.dart';
export 'refunds/outgoing_refund.dart';
export 'refunds/refund_events.dart';
export 'rules/money_rules.dart';
export 'rules/product_rules.dart';
