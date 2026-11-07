/// The app and the roots of the recipe.
library;

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';

import 'payments.dart';

/// The unit of work of the recipe. The stores are in memory, so a transaction has nothing to commit or roll back.
///
/// A real app uses the transactions of its database, for example `SqlUnitOfWork` of `cadence_sql`.
final paymentsWork = TransactionUnitOfWork<PaymentsRoot, PaymentsRoot, Object?>(
  begin: (root, options) async => const Pass(null),
  bind: (root, transaction, work) => root,
  commit: (transaction) async => Checked.ok,
  rollback: (transaction) async => Checked.ok,
  unbound: (root) => root,
);

/// The jobs of the app.
final paymentJobs = JobRegistry([markOrderPaid]);

// #docregion app
/// Builds the app from the [root]. The function does no I/O.
///
/// The jobs need a unit of work, an outbox and a job store: the engine adds each job to the outbox in the
/// transaction of the request, and the relay moves it to the queue. The webhook route has its own authenticator,
/// so the app needs no [auth].
Checked<SimpleApp<PaymentsRoot>> buildPaymentsApp(
  PaymentsRoot root, {
  Authenticator<PaymentsRoot>? auth,
  SecurityPolicy security = const SecurityPolicy.strict(),
  LogPolicy? logs,
  Clock clock = const Clock.system(),
}) => App.build(
  routes: [stripeRoute(clock: clock)],
  root: root,
  work: paymentsWork,
  effects: EffectHandling(outbox: (root) => root.outbox),
  jobs: Jobs(registry: paymentJobs, store: (root) => root.jobs),
  idempotency: IdempotencyKeys(store: (root) => root.idempotency),
  authenticator: auth,
  security: security,
  observability: logs == null ? const Observability.stdout() : Observability(logs: logs),
);
// #enddocregion app

/// Makes the root of the tooling commands, for example `cadence check`. It does no I/O.
PaymentsRoot toolingRoot() => PaymentsRoot(secrets: const ['whsec_tooling_signing_key'], orders: {'ord_1': .open});
