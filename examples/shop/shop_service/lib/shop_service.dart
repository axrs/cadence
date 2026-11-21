/// The internal models, stores and handlers of the shop service. Only the server uses this library.
///
/// The shop is the main example of cadence: a catalog of products, and the refunds of orders. Each request goes
/// through the same steps:
///
/// 1. A runtime gives the request to the app of `buildShopApp`. For example, `bin/server.dart` uses shelf.
/// 2. The engine finds the route in `routes.dart`, reads the request with its contract from `shop_contracts`, and
///    finds the caller with the authenticator, for example `StaffAuthenticator` in `staff.dart`.
/// 3. The engine begins a transaction with `shopWork`, and makes the `ShopDeps` of the request on it.
/// 4. The handler of the route uses the stores of `ShopDeps`, and gives a `Reply`. A handler can record an event.
/// 5. The engine commits the transaction, adds each event to the outbox, and encodes the response.
/// 6. After the response, the engine publishes each event with `shopEffects` on the `EventBus`.
///
/// The files:
///
/// | Folder or file | Contents |
/// |---|---|
/// | `build_shop_app.dart` | `buildShopApp` and `shopWork`: the app and its transactions. Start here |
/// | `routes.dart` | The list of all the routes |
/// | `shop_root.dart`, `*_root.dart` | The root: the things that live for the whole process, in memory or on Postgres |
/// | `roots.dart` | The roots and the authenticator of the `cadence` command |
/// | `shop_deps.dart` | `ShopDeps`: the stores that a handler gets for each request |
/// | `products/` | The model, the rules, the stores and the handlers of the products |
/// | `refunds/` | The models, the rules, the stores and the handler of the refunds |
/// | `staff.dart` | The staff, their roles and permissions, and the authenticator of the local server |
/// | `shop_effects.dart`, `events/` | How the events go out after the commit |
/// | `memory_*.dart` | The database in memory, with transactions, idempotency keys and the outbox |
/// | `minimum_version_interceptor.dart` | An interceptor that stops old clients |
/// | `shop_issue_messages.dart` | The English messages of the domain issues |
///
/// In `products/` and `refunds/`, each `*_handler.dart` file has a handler and the route of its endpoint. A
/// `*_store.dart` file has an interface and its store in memory. A `pg_*_store.dart` file has the same store on
/// Postgres. The handlers see only the interface, so they do not change between the two databases.
library;

export 'build_shop_app.dart';
export 'events/event_bus.dart';
export 'in_memory_idempotency_store.dart';
export 'in_memory_outbox_store.dart';
export 'local_root.dart';
export 'memory_database.dart';
export 'memory_guard.dart';
export 'minimum_version_interceptor.dart';
export 'postgres_root.dart';
export 'products/create_product_handler.dart';
export 'products/delete_product_handler.dart';
export 'products/export_products_handler.dart';
export 'products/get_product_handler.dart';
export 'products/list_products_handler.dart';
export 'products/patch_product_handler.dart';
export 'products/pg_product_store.dart';
export 'products/product.dart';
export 'products/product_draft_rules.dart';
export 'products/product_list.dart';
export 'products/product_responses.dart';
export 'products/product_store.dart';
export 'products/search_products_handler.dart';
export 'products/sqlite_product_store.dart';
export 'products/supplier_store.dart';
export 'products/update_product_handler.dart';
export 'refunds/create_refund_handler.dart';
export 'refunds/membership.dart';
export 'refunds/order.dart';
export 'refunds/order_store.dart';
export 'refunds/pg_order_store.dart';
export 'refunds/refund.dart';
export 'refunds/refund_rules.dart';
export 'refunds/shop_store.dart';
export 'refunds/sqlite_order_store.dart';
export 'roots.dart';
export 'routes.dart';
export 'shop_config.dart';
export 'shop_deps.dart';
export 'shop_effects.dart';
export 'shop_issue_messages.dart';
export 'shop_root.dart';
export 'shop_webhooks.dart';
export 'sqlite_root.dart';
export 'staff.dart';
