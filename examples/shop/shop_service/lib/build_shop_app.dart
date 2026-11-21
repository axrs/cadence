/// The app of the shop service, for each runtime.
///
/// Each runtime builds the app here: `bin/server.dart` (shelf), `bin/relic_server.dart` (relic), the tests and the
/// `cadence` command. Thus each one runs the same routes, policies and transactions.
library;

import 'dart:convert';
import 'dart:math';

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_sql/cadence_sql.dart';
import 'package:cadence_sqlite/cadence_sqlite.dart';

import 'memory_database.dart';
import 'minimum_version_interceptor.dart';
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
/// The app has a `MinimumVersionInterceptor`. If the root has a `minimumClientVersion`, a request from an older
/// client gets `400` with `ClientUpgradeRequired`. The default [codecs] give JSON only.
///
/// The app serves its OpenAPI document at `GET /openapi.json`, for each API version, to each caller. It is the same
/// document as the output of `cadence openapi`.
///
/// If you give [metrics], the app records its standard metrics in the registry too, and serves the admin routes:
/// `GET /_admin/ping`, `/_admin/health` (the checks of [shopHealthChecks]),
/// `/_admin/metrics` and `/_admin/info`. Each caller can use them. Thus serve them on a private port, for example
/// with `serveShelf(adminPort:)`.
///
/// If you give [logs], the app writes its logs with this policy, not with the policy of [observability]. `cadence dev`
/// gives a policy that writes text to the standard output.
///
/// The [paging] policy signs the cursors of `ListProducts`. The default has a random key for each process, so a
/// cursor stops working when the process stops. Give a policy with fixed keys if more than one process serves the
/// same clients.
///
/// Each request runs in a transaction of the database of the root. If the handler fails, the engine rolls back
/// the transaction, and no write stays. If an other request changed the same rows first, the commit gives
/// `Conflict(reason: 'concurrent_update')`. The engine then runs the request again. A root on Postgres works the
/// same, with `SqlUnitOfWork`.
///
/// The engine keeps the idempotency keys in the same transaction, in the table `idempotency`. It also adds the
/// outbox effects of [shopEffects] in the table `outbox`, and delivers the eager effects after the response. Run an
/// `OutboxRelay` with the same app for the effects that the engine did not deliver.
///
/// If the [root] has webhooks, the app also has their jobs, and each changed product goes to the subscriptions of
/// `product.changed`. See `ShopWebhooks`.
Checked<App<ShopRoot, ShopDeps>> buildShopApp(
  ShopRoot root, {
  required Authenticator<ShopDeps> auth,
  Observability observability = const Observability.stdout(),
  LogPolicy? logs,
  SecurityPolicy security = const SecurityPolicy.strict(),
  PagingPolicy? paging,
  CodecRegistry? codecs,
  MetricRegistry? metrics,
}) => App.build<ShopRoot, ShopDeps>(
  routes: [
    ...shopRoutes,
    // The OpenAPI document is at `/openapi.json`, and a page that shows it in a browser is at `/openapi`.
    // To serve only the document, give `ui: .none`.
    ...openApiRoutes(
      shopRoutes,
      title: 'shop_service',
      mediaTypes: [for (final codec in (codecs ?? _json).codecs) codec.mediaType.essence],
    ),
    if (metrics != null)
      ...adminRoutes<ShopDeps>(
        registry: metrics,
        checks: shopHealthChecks(root),
        info: const AppInfo(name: 'shop_service', apiVersions: ['1']),
        // A load balancer calls ping and health with no credential. The metrics and the info need the scope
        // `cadence:admin`.
        open: const {.ping, .health},
      ),
  ],
  root: root,
  work: shopWork,
  unbound: ShopDeps.unbound,
  idempotency: IdempotencyKeys(store: (deps) => deps.idempotency),
  effects: EffectHandling(registry: root.webhooks?.effects ?? shopEffects, outbox: (deps) => deps.outbox),
  jobs: switch (root.webhooks) {
    final webhooks? => Jobs(registry: webhooks.jobRegistry, store: (_) => webhooks.jobs),
    null => const Jobs(),
  },
  authenticator: auth,
  observability: metrics == null && logs == null
      ? observability
      : Observability(
          logs: logs ?? observability.logs,
          redaction: observability.redaction,
          metrics: metrics == null ? observability.metrics : MetricExport.composite([observability.metrics, metrics]),
          spans: observability.spans,
          traces: observability.traces,
        ),
  security: security,
  languages: const Languages(messages: ShopIssueMessages()),
  paging: paging ?? PagingPolicy(keys: [_randomKey]),
  codecs: codecs,
  interceptors: [
    MinimumVersionInterceptor<ShopRoot>(
      minimumOf: (root) => root.minimumClientVersion,
      encoder: ReplyEncoder(codecs ?? _json, messages: const ShopIssueMessages()),
    ),
  ],
);

/// The health checks of the shop: the check `database`.
///
/// On Postgres, the check begins a transaction at once, runs `SELECT 1`, and rolls it back. A transaction of the
/// shop opens its connection only at its first statement, so `HealthCheck.work` alone does not find a database that
/// is down. On SQLite, the check runs `SELECT 1` on a read connection. In memory, the check is `HealthCheck.work`.
List<HealthCheck> shopHealthChecks(ShopRoot root) => [
  if (root.sqlite case final sqlite?)
    HealthCheck(
      'database',
      () async => switch (await sqlite.read('SELECT 1')) {
        Fail(:final issues) => Health.unhealthy('SELECT 1 failed: ${issues.firstOrNull?.code ?? ''}'),
        Pass() => const Health.healthy(),
      },
    )
  else if (root.pool case final pool?)
    HealthCheck('database', () async {
      final begun = await pool.begin(const WorkOptions(readOnly: true), lazy: false);
      if (begun case Fail(:final issues)) return Health.unhealthy('no transaction: ${issues.first.code}');
      final tx = begun.valueOrNull!;
      final selected = await tx.execute('SELECT 1');
      await tx.rollback();
      return switch (selected) {
        Fail(:final issues) => Health.unhealthy('SELECT 1 failed: ${issues.first.code}'),
        Pass() => const Health.healthy(),
      };
    })
  else
    HealthCheck.work(shopWork, root),
];

/// The default codecs: JSON only. A request that accepts no JSON gets JSON too.
final _json = CodecRegistry(const [JsonCodec()], fallback: const JsonCodec());

/// A random key of 32 bytes, one for each process.
final _randomKey = base64Url.encode([for (var i = 0; i < 32; i++) Random.secure().nextInt(256)]);

/// The unit of work of the shop: one transaction for each request, in memory, in Postgres or in SQLite.
///
/// The root decides: a root with a `database` in memory gets a `MemoryTransaction`, a root with a `pool` gets a
/// `PgTx`, and a root with a `sqlite` database gets a `SqliteTx`. On SQLite, a request that writes waits for the one
/// write connection, and the isolation is always serializable. The transaction follows the `readOnly`, the `timeout` and the `isolation` of the `WorkOptions` of the
/// route. The default isolation is `repeatableRead`. A `GET` route is read-only by default.
const UnitOfWork<ShopRoot, ShopDeps> shopWork = ShopUnitOfWork();

/// The unit of work of [shopWork]. It gives each request to the unit of work of the database of the root.
final class ShopUnitOfWork implements UnitOfWork<ShopRoot, ShopDeps> {
  /// Makes the unit of work.
  const ShopUnitOfWork();

  /// The unit of work of a root with a database in memory.
  static final _memory = TransactionUnitOfWork<ShopRoot, ShopDeps, MemoryTransaction>(
    begin: (root, options) async => Pass(
      root.database!.begin(
        readOnly: options.readOnly ?? false,
        timeout: options.timeout,
        isolation: options.isolation ?? .repeatableRead,
      ),
    ),
    bind: ShopDeps.bound,
    commit: (transaction) => transaction.commit(),
    rollback: (transaction) async => transaction.rollback(),
    unbound: ShopDeps.unbound,
  );

  /// The unit of work of a root with a pool of Postgres connections.
  static final _postgres = SqlUnitOfWork<ShopRoot, ShopDeps, PgTx>(
    begin: (root, options) => root.pool!.begin(options.over(const WorkOptions(isolation: .repeatableRead))),
    bind: ShopDeps.boundPostgres,
    commit: (tx) => tx.commit(),
    rollback: (tx) => tx.rollback(),
    unbound: ShopDeps.unbound,
  );

  /// The unit of work of a root with a SQLite database.
  static final _sqlite = SqliteUnitOfWork<ShopRoot, ShopDeps>(
    database: (root) => root.sqlite!,
    bind: ShopDeps.boundSqlite,
    unbound: ShopDeps.unbound,
  );

  @override
  Future<Checked<Work<ShopDeps>>> begin(
    ShopRoot root, {
    required String requestId,
    WorkOptions options = const WorkOptions(),
  }) => switch ((root.sqlite, root.pool)) {
    (_?, _) => _sqlite,
    (_, _?) => _postgres,
    _ => _memory,
  }.begin(root, requestId: requestId, options: options);

  /// The default policy: 3 attempts. The two databases give the same signal for a concurrent update.
  @override
  RetryPolicy get retry => const RetryPolicy();

  @override
  ShopDeps Function(ShopRoot root) get unbound => ShopDeps.unbound;
}
