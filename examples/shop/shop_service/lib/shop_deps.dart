/// The dependencies of the shop service.
library;

import 'package:cadence/cadence.dart';

import 'events/event_bus.dart';
import 'memory_database.dart';
import 'memory_idempotency_store.dart';
import 'memory_outbox_store.dart';
import 'products/product_store.dart';
import 'products/supplier_store.dart';
import 'shop_root.dart';

/// The dependencies that the routes of the shop service get for each request.
final class ShopDeps {
  /// Makes the dependencies.
  const ShopDeps({
    required this.products,
    required this.idempotency,
    required this.outbox,
    required this.events,
    this.suppliers = const MemorySupplierStore.local(),
  });

  /// Makes the dependencies for a test. Each store that you do not give is an empty store in memory.
  ///
  /// Give only the stores that the test checks, for example a recording mock of a store. The default [events]
  /// bus writes no lines.
  factory ShopDeps.fake({
    ProductStore? products,
    IdempotencyStore? idempotency,
    OutboxStore? outbox,
    EventBus? events,
    SupplierStore? suppliers,
  }) => ShopDeps(
    products: products ?? MemoryProductStore(),
    idempotency: idempotency ?? MemoryIdempotencyStore.on({}),
    outbox: outbox ?? MemoryOutboxStore.on({}),
    events: events ?? LogEventBus(write: (_) {}),
    suppliers: suppliers ?? const MemorySupplierStore.local(),
  );

  /// Makes the dependencies of a request in the [transaction]. Each store calls `work.check()` before each call.
  factory ShopDeps.bound(ShopRoot root, MemoryTransaction transaction, Work<ShopDeps> work) => ShopDeps(
    products: transaction.products(work),
    idempotency: transaction.idempotency(work),
    outbox: transaction.outbox(work),
    events: root.events,
    suppliers: root.suppliers,
  );

  /// Makes the dependencies of a request with no transaction, from the committed rows of the [root].
  factory ShopDeps.unbound(ShopRoot root) => ShopDeps(
    products: root.database.products,
    idempotency: root.database.idempotency,
    outbox: root.database.outbox,
    events: root.events,
    suppliers: root.suppliers,
  );

  /// The products.
  final ProductStore products;

  /// The idempotency keys. The engine claims, completes and releases them. The handlers do not use this store.
  final IdempotencyStore idempotency;

  /// The outbox. The engine adds the outbox effects to it, and the relay delivers them. The handlers do not use it.
  final OutboxStore outbox;

  /// The bus of the events. Only the effect handlers publish on it.
  final EventBus events;

  /// The store of the suppliers.
  final SupplierStore suppliers;
}
