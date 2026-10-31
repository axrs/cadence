/// The public contracts of the shop service. Server code and client code can use them.
///
/// A contract tells how a request or a response looks on the wire, and how to read it into a Dart value. The
/// service reads each request with these contracts, and a client can send its requests with them. Thus the two
/// sides agree. The contracts do no I/O.
///
/// Each endpoint has its own file. A file has the incoming contract of the request, the `Endpoint` (its method,
/// path, authentication and responses), and the domain issues that the endpoint can give.
///
/// | Folder or file | Contents |
/// |---|---|
/// | `products/` | The endpoints of the catalog: get, search, list, make, change, delete and export products |
/// | `products/outgoing_*.dart` | The public form of a product and of an amount of money in a response |
/// | `products/product_created.dart` | The event `ProductCreated`, which the shop publishes after a commit |
/// | `refunds/` | `CreateRefund`, the public form of a refund, and the events of a refund |
/// | `rules/` | The rules of the fields, for example the length of a name. Requests and responses share them |
/// | `client_version.dart` | The issue of a client that is too old for the shop |
///
/// The files that end in `.g.dart` come from `cadence_contract_gen`. Do not change them by hand.
///
/// Do not import `shop_service` here. A client must not see the code of the server.
library;

export 'client_version.dart';
export 'products/create_product.dart';
export 'products/delete_product.dart';
export 'products/export_products.dart';
export 'products/get_product.dart';
export 'products/incoming_patch_product.dart';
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
