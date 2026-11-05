/// The app of the to-do service.
///
/// This file joins the parts of the service: the routes, the unit of work, the outbox and the effects.
/// `bin/server.dart`, the tests and the `cadence` command all call [buildTodoApp], so each one runs the same app.
library;

import 'dart:convert';
import 'dart:math';

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cqrs_contracts/cqrs_contracts.dart';

import 'read/query_handlers.dart';
import 'read/task_projector.dart';
import 'tasks/task_handlers.dart';
import 'todo_database.dart';
import 'todo_deps.dart';

/// All routes of the to-do service, in the sequence of the startup listing.
final todoRoutes = <Route<Object?, TodoDeps>>[
  CreateTaskHandler.route,
  UpdateTaskHandler.route,
  DeleteTaskHandler.route,
  GetTaskHandler.route,
  ListTasksHandler.route,
];

/// How the service delivers each event that a command records.
///
/// `TaskChanged` goes through the outbox. The engine adds it in the transaction of the command, and delivers it
/// after the response. If that fails, the relay delivers it later. The events of one task go out in sequence.
///
/// The handler of the event is the `TaskProjector`, so each change updates the read model as a side effect.
/// Thus the read model is behind the write model for a short time after each command.
final todoEffects = EffectRegistry<TodoDeps>([
  EffectRoute.outbox<TaskChanged, TodoDeps>(
    TaskChanged.contract,
    handle: (event, ctx, deps) => TaskProjector(deps.views).apply(event, ctx),
    eager: true,
    orderingKey: (event) => event.taskId,
  ),
]);

/// The unit of work of the service: one [TodoTransaction] for each request, and for each delivery of an event.
final todoWork = TransactionUnitOfWork<TodoDatabase, TodoDeps, TodoTransaction>(
  begin: (database, options) async => Pass(database.begin()),
  bind: (database, transaction, work) => TodoDeps.on(transaction, now: database.now),
  commit: (transaction) => transaction.commit(),
  rollback: (transaction) => transaction.rollback(),
  unbound: _unbound,
);

/// Gives the dependencies with no transaction. They read the committed rows of the [database].
///
/// The engine uses them outside a unit of work, for example when the relay claims the entries of the outbox.
TodoDeps _unbound(TodoDatabase database) => TodoDeps.on(database, now: database.now);

/// Builds the app of the to-do service on the [database].
///
/// The function does not throw. If the build fails, the result is a `Fail` with all startup issues. The [paging]
/// policy signs the cursors of `ListTasks`. The default has a random key for each process.
///
/// If you give [logs], the app writes its logs with this policy, not with the policy of [observability]. `cadence dev`
/// gives a policy that writes text to the standard output.
///
/// The `cadence` command gives [auth] and [security]. Each route of the service has no authentication, so the app
/// does not use the identity of a caller. `cadence dev` gives a relaxed [security] for a local machine.
///
/// Each request runs in a transaction. A command changes the write model and records `TaskChanged` in the same
/// transaction, so the event is in the outbox only if the change commits.
Checked<App<TodoDatabase, TodoDeps>> buildTodoApp(
  TodoDatabase database, {
  Observability observability = const Observability.stdout(),
  LogPolicy? logs,
  PagingPolicy? paging,
  Authenticator<TodoDeps>? auth,
  SecurityPolicy security = const SecurityPolicy.strict(),
}) => App.build<TodoDatabase, TodoDeps>(
  routes: todoRoutes,
  root: database,
  work: todoWork,
  unbound: _unbound,
  effects: EffectHandling(registry: todoEffects, outbox: (deps) => deps.outbox),
  observability: logs == null
      ? observability
      : Observability(
          logs: logs,
          redaction: observability.redaction,
          metrics: observability.metrics,
          spans: observability.spans,
          traces: observability.traces,
        ),
  authenticator: auth,
  security: security,
  paging: paging ?? PagingPolicy(keys: [_randomKey]),
);

/// A random key of 32 bytes, one for each process. A cursor stops working when the process stops.
final _randomKey = base64Url.encode([for (var i = 0; i < 32; i++) Random.secure().nextInt(256)]);
