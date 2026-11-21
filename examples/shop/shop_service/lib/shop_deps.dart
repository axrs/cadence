/// The dependencies of the shop service.
///
/// The engine makes one `ShopDeps` for each request with `shopWork`. Thus each store uses the transaction of that
/// request. A handler takes only the stores that it needs, in the static function `_create` of its route.
library;

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_sql/cadence_sql.dart';
import 'package:cadence_sqlite/cadence_sqlite.dart';

import 'events/event_bus.dart';
import 'in_memory_idempotency_store.dart';
import 'in_memory_outbox_store.dart';
import 'memory_database.dart';
import 'products/pg_product_store.dart';
import 'products/product_store.dart';
import 'products/sqlite_product_store.dart';
import 'products/supplier_store.dart';
import 'refunds/order.dart';
import 'refunds/order_store.dart';
import 'refunds/pg_order_store.dart';
import 'refunds/refund.dart';
import 'refunds/shop_store.dart';
import 'refunds/sqlite_order_store.dart';
import 'shop_root.dart';
import 'shop_webhooks.dart';

/// The dependencies that the routes of the shop service get for each request.
final class ShopDeps {
  /// Makes the dependencies.
  const ShopDeps({
    required this.products,
    required this.idempotency,
    required this.outbox,
    required this.events,
    required this.orders,
    this.suppliers = const InMemorySupplierStore.local(),
    this.shops = const InMemoryShopStore.local(),
    this.clock = const Clock.system(),
    this.webhooks,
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
    OrderStore? orders,
    ShopStore? shops,
    Clock? clock,
    ShopWebhooks? webhooks,
  }) => ShopDeps(
    products: products ?? InMemoryProductStore(),
    idempotency: idempotency ?? InMemoryIdempotencyStore.on({}),
    outbox: outbox ?? InMemoryOutboxStore.on({}),
    events: events ?? LogEventBus(write: (_) {}),
    suppliers: suppliers ?? const InMemorySupplierStore.local(),
    orders: orders ?? InMemoryOrderStore.on({}, {}),
    shops: shops ?? const InMemoryShopStore.local(),
    clock: clock ?? const Clock.system(),
    webhooks: webhooks,
  );

  /// Makes the dependencies of a request in the [transaction]. Each store calls `work.check()` before each call.
  factory ShopDeps.bound(ShopRoot root, MemoryTransaction transaction, Work<ShopDeps> work) => ShopDeps(
    products: transaction.products(work),
    idempotency: transaction.idempotency(work),
    outbox: transaction.outbox(work),
    events: root.events,
    suppliers: root.suppliers,
    orders: transaction.orders(work),
    shops: root.shops,
    clock: root.clock,
    webhooks: root.webhooks,
  );

  /// Makes the dependencies of a request in the Postgres transaction [tx]. Each store calls `work.check()` before
  /// each call.
  factory ShopDeps.boundPostgres(ShopRoot root, PgTx tx, Work<ShopDeps> work) => ShopDeps(
    products: PgProductStore(tx, work: work),
    idempotency: PgIdempotencyStore(tx, work: work),
    outbox: PgOutboxStore(tx, work: work),
    events: root.events,
    suppliers: root.suppliers,
    orders: PgOrderStore(tx, work: work),
    shops: root.shops,
    clock: root.clock,
    webhooks: root.webhooks,
  );

  /// Makes the dependencies of a request in the SQLite transaction [tx]. Each store calls `work.check()` before
  /// each call.
  factory ShopDeps.boundSqlite(ShopRoot root, SqliteTx tx, Work<ShopDeps> work) => ShopDeps(
    products: SqliteProductStore(tx, work: work),
    idempotency: SqliteIdempotencyStore(tx, work: work),
    outbox: SqliteOutboxStore(tx, work: work),
    events: root.events,
    suppliers: root.suppliers,
    orders: SqliteOrderStore(tx, work: work),
    shops: root.shops,
    clock: root.clock,
    webhooks: root.webhooks,
  );

  /// Makes the dependencies of a request with no transaction.
  ///
  /// In memory, the stores use the committed rows of the [root]. On Postgres, each call of the products runs in a
  /// short transaction of its own, and the same on SQLite. A route with no transaction has no idempotency and no
  /// outbox, so on Postgres and on SQLite these stores refuse each call.
  factory ShopDeps.unbound(ShopRoot root) => switch ((root.database, root.sqlite, root.pool)) {
    (final database?, _, _) => ShopDeps(
      products: database.products,
      idempotency: database.idempotency,
      outbox: database.outbox,
      events: root.events,
      suppliers: root.suppliers,
      orders: database.orders,
      shops: root.shops,
      clock: root.clock,
      webhooks: root.webhooks,
    ),
    (_, final sqlite?, _) => ShopDeps(
      products: SqliteProductStore.unbound(sqlite),
      idempotency: const _NoIdempotencyStore(),
      outbox: const _NoOutboxStore(),
      events: root.events,
      suppliers: root.suppliers,
      orders: const _NoOrderStore(),
      shops: root.shops,
      clock: root.clock,
      webhooks: root.webhooks,
    ),
    (_, _, final pool) => ShopDeps(
      products: PgProductStore.unbound(pool!),
      idempotency: const _NoIdempotencyStore(),
      outbox: const _NoOutboxStore(),
      events: root.events,
      suppliers: root.suppliers,
      orders: const _NoOrderStore(),
      shops: root.shops,
      clock: root.clock,
      webhooks: root.webhooks,
    ),
  };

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

  /// The orders and their refunds.
  final OrderStore orders;

  /// The shops and their plans.
  final ShopStore shops;

  /// The clock of the refund rules.
  final Clock clock;

  /// The webhooks of the shop, or `null` if it sends no webhook. A handler gives it to `recordProductChanged`.
  final ShopWebhooks? webhooks;
}

/// The refusal of the stores of a route with no transaction.
Fail<Never> _noWork(String store) =>
    Fail(Issues.single(Unexpected(StateError('A route with no work has no $store. Use WorkScope.request.'))));

/// The idempotency store of a route with no transaction on Postgres. `App.build` refuses idempotency on such a
/// route, so the engine does not call it.
final class _NoIdempotencyStore implements IdempotencyStore {
  /// Makes the store.
  const _NoIdempotencyStore();

  @override
  Future<Checked<IdempotencyClaim>> claim(
    IdempotencyScopedKey key,
    String fingerprint, {
    required Duration lease,
  }) async => _noWork('idempotency store');

  @override
  Future<Checked<void>> complete(
    IdempotencyScopedKey key,
    StoredResponse response, {
    required Duration retention,
  }) async => _noWork('idempotency store');

  @override
  Future<Checked<void>> release(IdempotencyScopedKey key) async => Checked.ok;
}

/// The order store of a route with no transaction on Postgres. No such route reads or writes the orders.
final class _NoOrderStore implements OrderStore {
  /// Makes the store.
  const _NoOrderStore();

  @override
  Future<Checked<Order?>> findInShop(String shopId, String orderId) async => _noWork('order store');

  @override
  Future<Checked<Refund>> recordRefund(RefundDraft draft) async => _noWork('order store');
}

/// The outbox of a route with no transaction on Postgres. Such a route records no outbox effects.
final class _NoOutboxStore implements OutboxStore {
  /// Makes the store.
  const _NoOutboxStore();

  @override
  Future<Checked<void>> append(List<EffectEnvelope> envelopes) async => _noWork('outbox');

  @override
  Future<Checked<List<OutboxEntry>>> claim({
    required int limit,
    required Duration lease,
    required Duration eagerGrace,
  }) async => _noWork('outbox');

  @override
  Future<Checked<void>> delivered(String effectId, {int? attempt}) async => _noWork('outbox');

  @override
  Future<Checked<void>> retryLater(
    String effectId, {
    required DateTime at,
    required Issues issues,
    int? attempt,
  }) async => _noWork('outbox');

  @override
  Future<Checked<void>> dead(String effectId, {required Issues issues, int? attempt}) async => _noWork('outbox');
}
