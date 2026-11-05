/// The app and the roots of the recipe.
library;

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';

import 'orders.dart';

/// The unit of work of the recipe. The stores are in memory, so a transaction has nothing to commit or roll back.
final ordersWork = TransactionUnitOfWork<OrdersRoot, OrdersRoot, Object?>(
  begin: (root, options) async => const Pass(null),
  bind: (root, transaction, work) => root,
  commit: (transaction) async => Checked.ok,
  rollback: (transaction) async => Checked.ok,
  unbound: (root) => root,
);

// #docregion app
/// The status resource of the operations: `GET` and `DELETE /operations/:operationId`.
final orderOperations = Operations<OrdersRoot>(store: (root) => root.operations, cancellable: true);

/// The routes of the recipe.
final orderRoutes = <Route<Object?, OrdersRoot>>[
  const Route<String, OrdersRoot>.of(Orders.startOrderExport, StartOrderExportHandler.new),
  const Route<String, OrdersRoot>.of(Orders.getOrderExport, GetOrderExportHandler.new),
  ...orderOperations.routes,
];

/// The jobs of the recipe.
final orderJobs = JobRegistry([Orders.exportOrders]);

/// Builds the app from the [root]. The function does no I/O. The routes need no [auth].
Checked<SimpleApp<OrdersRoot>> buildOrdersApp(
  OrdersRoot root, {
  Authenticator<OrdersRoot>? auth,
  SecurityPolicy security = const SecurityPolicy.strict(),
  LogPolicy? logs,
}) => App.build(
  routes: orderRoutes,
  root: root,
  work: ordersWork,
  effects: EffectHandling(outbox: (deps) => deps.outbox),
  jobs: Jobs(registry: orderJobs, store: (deps) => deps.jobs),
  operations: (deps) => deps.operations,
  authenticator: auth,
  security: security,
  observability: logs == null ? const Observability.stdout() : Observability(logs: logs),
);
// #enddocregion app

/// Makes the root of the tooling commands, for example `cadence check`. It does no I/O.
OrdersRoot toolingRoot() => .new();
