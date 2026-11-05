/// The app and the roots of the recipe.
library;

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';

import 'orders.dart';
import 'saga.dart';
import 'systems.dart';

/// The unit of work of the recipe. The stores are in memory, so a transaction has nothing to commit or roll back.
///
/// A real app uses the transactions of its database, for example `SqlUnitOfWork` of `cadence_sql`. Then the order
/// and the job of the next step commit together.
final ordersWork = TransactionUnitOfWork<OrdersRoot, OrdersRoot, Object?>(
  begin: (root, options) async => const Pass(null),
  bind: (root, transaction, work) => root,
  commit: (transaction) async => Checked.ok,
  rollback: (transaction) async => Checked.ok,
  unbound: (root) => root,
);

/// Finds the user of a bearer token in a fixed table.
///
/// Warning: Do not use this authenticator in production. The tokens are fixed texts. Use it only on a local machine
/// and in tests.
final class LocalAuthenticator implements Authenticator<OrdersRoot> {
  /// Makes the authenticator.
  const LocalAuthenticator();

  /// The subject of each token.
  static const tokens = {'local-ana': 'usr_ana', 'local-ben': 'usr_ben'};

  @override
  Future<AuthOutcome> authenticate(RawRequest request, OrdersRoot dependencies) async {
    final header = request.header('authorization');
    if (header == null) return const Anonymous();
    final subject = header.startsWith('Bearer ') ? tokens[header.substring(7)] : null;
    if (subject == null) return Refused(Issues.single(const AuthenticationInvalid('the token is not known')));
    return Authenticated(Identity(subject: subject, issuer: 'orders-local', kind: .user));
  }
}

/// The routes of the recipe.
const orderRoutes = <Route<Object?, OrdersRoot>>[
  Route<IncomingPlaceOrder, OrdersRoot>.of(placeOrder, PlaceOrderHandler.new),
  Route<String, OrdersRoot>.of(getOrder, GetOrderHandler.new),
];

/// Builds the app from the [root]. The function does no I/O. The default [auth] is [LocalAuthenticator].
Checked<SimpleApp<OrdersRoot>> buildOrdersApp(
  OrdersRoot root, {
  Authenticator<OrdersRoot>? auth,
  SecurityPolicy security = const SecurityPolicy.strict(),
  LogPolicy? logs,
}) => App.build(
  routes: orderRoutes,
  root: root,
  work: ordersWork,
  effects: EffectHandling(outbox: (root) => root.outbox),
  jobs: Jobs(registry: sagaJobs, store: (root) => root.jobs),
  idempotency: IdempotencyKeys(store: (root) => root.idempotency),
  authenticator: auth ?? const LocalAuthenticator(),
  security: security,
  observability: logs == null ? const Observability.stdout() : Observability(logs: logs),
);

/// Makes the root of the tooling commands and of `bin/server.dart`: the systems in memory, with 5 lamps in stock.
OrdersRoot toolingRoot() => OrdersRoot(payments: MemoryPaymentGateway(), warehouse: MemoryWarehouse({'lamp': 5}));
