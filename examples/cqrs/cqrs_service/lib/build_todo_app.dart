/// The app of the to-do service.
library;

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cqrs_contracts/cqrs_contracts.dart';

import 'tasks/task_handlers.dart';
import 'todo_database.dart';
import 'todo_deps.dart';

/// All routes of the to-do service, in the sequence of the startup listing.
final todoRoutes = <Route<Object?, TodoDeps>>[
  CreateTaskHandler.route,
  UpdateTaskHandler.route,
  DeleteTaskHandler.route,
];

/// How the service delivers each event that a command records.
///
/// `TaskChanged` goes through the outbox. The engine adds it in the transaction of the command, and delivers it
/// after the response. If that fails, the relay delivers it later. The events of one task go out in sequence.
final todoEffects = EffectRegistry<TodoDeps>([
  EffectRoute.outbox<TaskChanged, TodoDeps>(
    TaskChanged.contract,
    handle: (event, ctx, deps) async {
      ctx.logger.info('task.event', {
        'taskId': event.taskId,
        'change': event.change.name,
        'taskVersion': event.version,
      });
      return Checked.ok;
    },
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

TodoDeps _unbound(TodoDatabase database) => TodoDeps.on(database, now: database.now);

/// Builds the app of the to-do service on the [database].
///
/// The function does not throw. If the build fails, the result is a `Fail` with all startup issues.
///
/// Each request runs in a transaction. A command changes the write model and records `TaskChanged` in the same
/// transaction, so the event is in the outbox only if the change commits.
Checked<App<TodoDatabase, TodoDeps>> buildTodoApp(
  TodoDatabase database, {
  Observability observability = const Observability.stdout(),
}) => App.build<TodoDatabase, TodoDeps>(
  routes: todoRoutes,
  root: database,
  work: todoWork,
  unbound: _unbound,
  outbox: (deps) => deps.outbox,
  effects: todoEffects,
  observability: observability,
);
