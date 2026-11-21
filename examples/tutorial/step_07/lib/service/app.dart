/// The app of the shop service: its dependencies, its routes and its roots.
library;

import 'dart:io';

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_sql/cadence_sql.dart';
import 'package:postgres/postgres.dart' show Pool;

import 'effects.dart';
import 'handlers.dart';
import 'in_memory_key_store.dart';
import 'pg_product_store.dart';
import 'product_feed.dart';
import 'product_store.dart';

// #docregion deps
/// The dependencies that the route factories get. They are also the root of the app.
///
/// A root with a [pool] uses Postgres. The unit of work begins a transaction for each request, and [ShopDeps.bound]
/// gives the stores of that transaction. A root with no [pool] has its stores in memory.
final class ShopDeps {
  /// Makes the dependencies.
  const ShopDeps({required this.products, required this.keys, required this.feed, this.pool});

  /// Makes the dependencies of a test. Each part that you do not give is an empty part in memory.
  factory ShopDeps.fake({ProductStore? products, ProductFeed? feed}) => ShopDeps(
    products: products ?? InMemoryProductStore(),
    keys: InMemoryKeyStore(),
    feed: feed ?? MemoryProductFeed(),
  );

  /// Makes the root on the Postgres [pool], with the [feed].
  factory ShopDeps.postgres(PgPool pool, {required ProductFeed feed}) =>
      ShopDeps(products: PgProductStore.unbound(pool), keys: InMemoryKeyStore(), feed: feed, pool: pool);

  /// Makes the dependencies of one request, in the transaction [tx] of the request.
  ///
  /// The idempotency keys are in the same transaction as the products. Thus a key and the product that it made
  /// commit together, or not at all.
  factory ShopDeps.bound(ShopDeps root, PgTx tx, Work<ShopDeps> work) => ShopDeps(
    products: PgProductStore(tx, work: work),
    keys: PgIdempotencyStore(tx, work: work),
    feed: root.feed,
    pool: root.pool,
  );

  /// The store of the products.
  final ProductStore products;

  /// The store of the idempotency keys.
  final IdempotencyStore keys;

  /// The feed of the catalog.
  final ProductFeed feed;

  /// The pool of Postgres connections, or `null` if the stores are in memory.
  final PgPool? pool;
}
// #enddocregion deps

// #docregion routes
/// All routes of the service. Add the route of each new handler here.
const serviceRoutes = <Route<Object?, ShopDeps>>[
  GetProductHandler.route,
  SearchProductsHandler.route,
  CreateProductHandler.route,
  UpdateProductHandler.route,
  DeleteProductHandler.route,
];
// #enddocregion routes

// #docregion build
/// Builds the app from the [root]. The runtimes, the tests and the `cadence` command use this function.
///
/// The function does no I/O. If the configuration has an error, the result is a `Fail` with all issues.
///
/// - [auth]: the authenticator. The writes need a caller. `cadence dev` gives the authenticator of `auth.dev`.
/// - [security]: the security policy. The default is strict. `cadence dev` gives a relaxed policy.
/// - [logs]: the log policy. `cadence dev` gives a text log.
Checked<SimpleApp<ShopDeps>> buildShopApp(
  ShopDeps root, {
  Authenticator<ShopDeps>? auth,
  SecurityPolicy security = const SecurityPolicy.strict(),
  LogPolicy? logs,
}) => App.build(
  routes: serviceRoutes,
  root: root,
  work: const ShopUnitOfWork(),
  idempotency: IdempotencyKeys(store: (deps) => deps.keys),
  effects: EffectHandling(registry: shopEffects),
  authenticator: auth,
  security: security,
  observability: logs == null ? const Observability.stdout() : Observability(logs: logs),
);
// #enddocregion build

// #docregion work
/// The unit of work of the service: one Postgres transaction for each request.
///
/// If the root has no pool, the stores are in memory, and each request uses the root.
final class ShopUnitOfWork implements UnitOfWork<ShopDeps, ShopDeps> {
  /// Makes the unit of work.
  const ShopUnitOfWork();

  static final _postgres = SqlUnitOfWork<ShopDeps, ShopDeps, PgTx>(
    begin: (root, options) => root.pool!.begin(options),
    bind: ShopDeps.bound,
    commit: (tx) => tx.commit(),
    rollback: (tx) => tx.rollback(),
    unbound: (root) => root,
  );

  static final _memory = TransactionUnitOfWork<ShopDeps, ShopDeps, ShopDeps>(
    begin: (root, options) async => Pass(root),
    bind: (root, transaction, work) => root,
    commit: (transaction) async => const Pass(null),
    rollback: (transaction) async => const Pass(null),
    unbound: (root) => root,
  );

  @override
  Future<Checked<Work<ShopDeps>>> begin(
    ShopDeps root, {
    required String requestId,
    WorkOptions options = const WorkOptions(),
  }) => (root.pool == null ? _memory : _postgres).begin(root, requestId: requestId, options: options);

  @override
  RetryPolicy get retry => const RetryPolicy();

  @override
  ShopDeps Function(ShopDeps root) get unbound =>
      (root) => root;
}
// #enddocregion work

// #docregion roots
/// Makes the root of the tooling commands, for example `cadence check`. It does no I/O.
ShopDeps toolingRoot() => ShopDeps.fake();

/// The products of the dev root.
const _seed = [
  Product(id: 'prd_1', name: 'Desk lamp', priceCents: 4500),
  Product(id: 'prd_2', name: 'Floor lamp', priceCents: 12900),
  Product(id: 'prd_3', name: 'Desk chair', priceCents: 15900),
];

/// Makes the root of `cadence dev` and of `bin/server.dart`, with three products.
///
/// If the environment variable `DATABASE_URL` has a value, the root uses that Postgres database. It does not
/// change the database: apply the files of `migrations` and `dev_data` with Flyway before the start. If
/// `DATABASE_URL` has no value, the store is in memory.
///
/// If the database is not available, the result is a `Fail`. This function does not throw.
Future<Checked<ShopDeps>> devRoot() async {
  final url = Platform.environment['DATABASE_URL'];
  const feed = StdoutProductFeed();
  if (url == null || url.isEmpty) {
    return Pass(ShopDeps(products: InMemoryProductStore(_seed), keys: InMemoryKeyStore(), feed: feed));
  }
  final PgPool pool;
  try {
    pool = PgPool(Pool<Object?>.withUrl(url));
  } on Object catch (error, stackTrace) {
    return Fail(Issues.single(Unexpected(error, stackTrace)));
  }
  // Open one connection, so that a wrong URL or a database that is not there stops the start.
  switch (await pool.begin(const WorkOptions(readOnly: true), lazy: false)) {
    case Fail(:final issues):
      await pool.close();
      return Fail(issues);
    case Pass(value: final tx):
      await tx.rollback();
  }
  return Pass(ShopDeps.postgres(pool, feed: feed));
}
// #enddocregion roots
