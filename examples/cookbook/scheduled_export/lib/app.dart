/// The app and the roots of the recipe.
library;

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';

import 'exports.dart';

/// The unit of work of the recipe. The stores are in memory, so a transaction has nothing to commit or roll back.
final exportsWork = TransactionUnitOfWork<ExportsRoot, ExportsRoot, Object?>(
  begin: (root, options) async => const Pass(null),
  bind: (root, transaction, work) => root,
  commit: (transaction) async => Checked.ok,
  rollback: (transaction) async => Checked.ok,
  unbound: (root) => root,
);

/// The routes of the recipe.
const exportRoutes = <Route<Object?, ExportsRoot>>[
  Route<String, ExportsRoot>.of(getExport, GetExportHandler.new),
  Route<String, ExportsRoot>.of(downloadExport, DownloadExportHandler.new),
];

/// The jobs of the recipe.
final exportJobs = JobRegistry([dailySalesExport]);

/// Builds the app from the [root]. The function does no I/O. The routes need no [auth].
Checked<SimpleApp<ExportsRoot>> buildExportsApp(
  ExportsRoot root, {
  Authenticator<ExportsRoot>? auth,
  SecurityPolicy security = const SecurityPolicy.strict(),
  LogPolicy? logs,
}) => App.build(
  routes: exportRoutes,
  root: root,
  work: exportsWork,
  effects: EffectHandling(outbox: (root) => root.outbox),
  jobs: Jobs(registry: exportJobs, store: (root) => root.jobs),
  authenticator: auth,
  security: security,
  observability: logs == null ? const Observability.stdout() : Observability(logs: logs),
);

/// Makes the root of the tooling commands, for example `cadence check`. It does no I/O.
ExportsRoot toolingRoot() => ExportsRoot();
