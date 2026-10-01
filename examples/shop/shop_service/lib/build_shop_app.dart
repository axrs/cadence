/// The app of the shop service, for each runtime.
library;

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';

import 'memory_database.dart';
import 'routes.dart';
import 'shop_deps.dart';
import 'shop_effects.dart';
import 'shop_issue_messages.dart';
import 'shop_root.dart';

/// Builds the app of the shop service from the [root].
///
/// Each runtime calls this function. Only the [root] and the authenticator [auth] are different. The function does
/// not throw. If the build fails, the result is a `Fail` with all startup issues.
///
/// The default [security] is `SecurityPolicy.strict()`. `cadence dev` gives `SecurityPolicy.relaxed()`.
///
/// Each request runs in a transaction of the database of the root. If the handler fails, the engine rolls back
/// the transaction, and no write stays. If an other request changed the same rows first, the commit gives
/// `Conflict(reason: 'concurrent_update')`. The engine then runs the request again. A later change adds the same unit of work
/// on Postgres.
///
/// The engine keeps the idempotency keys in the same transaction, in the table `idempotency`. It also adds the
/// outbox effects of [shopEffects] in the table `outbox`, and delivers the eager effects after the response. Run an
/// `OutboxRelay` with the same app for the effects that the engine did not deliver.
Checked<App<ShopRoot, ShopDeps>> buildShopApp(
  ShopRoot root, {
  required Authenticator<ShopDeps> auth,
  Observability observability = const Observability.stdout(),
  SecurityPolicy security = const SecurityPolicy.strict(),
}) => App.build<ShopRoot, ShopDeps>(
  routes: shopRoutes,
  root: root,
  work: shopWork,
  unbound: ShopDeps.unbound,
  idempotency: (deps) => deps.idempotency,
  outbox: (deps) => deps.outbox,
  effects: shopEffects,
  authenticator: auth,
  observability: observability,
  security: security,
  messages: const ShopIssueMessages(),
);

/// The unit of work of the shop: one [MemoryTransaction] for each request.
///
/// The transaction follows the `readOnly`, the `timeout` and the `isolation` of the `WorkOptions` of the route. The
/// default isolation is `repeatableRead`. A `GET` route is
/// read-only by default.
final shopWork = TransactionUnitOfWork<ShopRoot, ShopDeps, MemoryTransaction>(
  begin: (root, options) async => Pass(
    root.database.begin(
      readOnly: options.readOnly ?? false,
      timeout: options.timeout,
      isolation: options.isolation ?? Isolation.repeatableRead,
    ),
  ),
  bind: ShopDeps.bound,
  commit: (transaction) => transaction.commit(),
  rollback: (transaction) async => transaction.rollback(),
  unbound: ShopDeps.unbound,
);
