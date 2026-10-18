/// The app of the shop service: its dependencies, its routes and its roots.
library;

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';

import 'handlers.dart';
import 'product_store.dart';

// #docregion deps
/// The dependencies that the route factories get.
final class ShopDeps {
  /// Makes the dependencies.
  const ShopDeps({required this.products});

  /// Makes the dependencies of a test. Each store that you do not give is an empty store in memory.
  factory ShopDeps.fake({ProductStore? products}) => ShopDeps(products: products ?? MemoryProductStore());

  /// The store of the products.
  final ProductStore products;
}
// #enddocregion deps

// #docregion routes
/// All routes of the service. Add the route of each new handler here.
const serviceRoutes = <Route<Object?, ShopDeps>>[
  GetProductHandler.route,
  SearchProductsHandler.route,
  CreateProductHandler.route,
];
// #enddocregion routes

// #docregion build
/// Builds the app from the [root]. The runtimes, the tests and the `cadence` command use this function.
///
/// The function does no I/O. If the configuration has an error, the result is a `Fail` with all issues.
///
/// - [auth]: the authenticator. The routes of this step need none.
/// - [security]: the security policy. The default is strict. `cadence dev` gives a relaxed policy.
/// - [logs]: the log policy. `cadence dev` gives a text log.
Checked<App<ShopDeps, ShopDeps>> buildShopApp(
  ShopDeps root, {
  Authenticator<ShopDeps>? auth,
  SecurityPolicy security = const SecurityPolicy.strict(),
  LogPolicy? logs,
}) => App.build<ShopDeps, ShopDeps>(
  routes: serviceRoutes,
  root: root,
  work: const UnitOfWork.none(reason: 'the products are in memory'),
  authenticator: auth,
  security: security,
  observability: logs == null ? const Observability.stdout() : Observability(logs: logs),
);
// #enddocregion build

// #docregion roots
/// Makes the root of the tooling commands, for example `cadence check`. It does no I/O.
ShopDeps toolingRoot() => ShopDeps.fake();

/// Makes the root of `cadence dev` and of `bin/server.dart`: a store in memory with three products.
ShopDeps devRoot() => ShopDeps(
  products: MemoryProductStore(const [
    Product(id: 'prd_1', name: 'Desk lamp', priceCents: 4500),
    Product(id: 'prd_2', name: 'Floor lamp', priceCents: 12900),
    Product(id: 'prd_3', name: 'Desk chair', priceCents: 15900),
  ]),
);
// #enddocregion roots
