/// The app of the shop service, for each runtime.
library;

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';

import 'routes.dart';
import 'shop_deps.dart';
import 'shop_issue_messages.dart';
import 'shop_root.dart';

/// Builds the app of the shop service from the [root].
///
/// Each runtime calls this function. Only the [root] and the authenticator [auth] are different. The function does
/// not throw. If the build fails, the result is a `Fail` with all startup issues.
///
/// The stores of the root are in memory now, so the requests run with no transaction. A later change adds a unit of work
/// on Postgres.
Checked<App<ShopRoot, ShopDeps>> buildShopApp(
  ShopRoot root, {
  required Authenticator<ShopDeps> auth,
  Observability observability = const Observability.stdout(),
}) => App.build<ShopRoot, ShopDeps>(
  routes: shopRoutes,
  root: root,
  work: const UnitOfWork.none(reason: 'the stores are in memory and have no transactions'),
  unbound: ShopDeps.unbound,
  authenticator: auth,
  observability: observability,
  messages: const ShopIssueMessages(),
);
