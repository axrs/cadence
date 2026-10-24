/// The store, the handler, the app and the roots of the recipe.
library;

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_test/cadence_test.dart' show InMemoryKeyset;

import 'contracts.dart';

// #docregion store
/// The store of the tasks.
abstract interface class TaskStore {
  /// Gives the page of the tasks that agree with the [filter]. This method does not throw.
  Future<Checked<Page<Task>>> list(PageRequest<TaskSort> page, TaskFilter filter);
}

/// A [TaskStore] in memory. It pages with the same rules as a keyset in SQL.
final class MemoryTaskStore implements TaskStore {
  /// Makes the store with the [tasks].
  MemoryTaskStore([Iterable<Task> tasks = const []]) : tasks = [...tasks];

  /// The tasks.
  final List<Task> tasks;

  static final _keyset = InMemoryKeyset<Task, TaskSort>(
    sorts: {TaskSort.title: (task) => task.title, TaskSort.priority: (task) => task.priority},
    tieBreaker: (task) => task.id,
  );

  @override
  Future<Checked<Page<Task>>> list(PageRequest<TaskSort> page, TaskFilter filter) async => Pass(
    _keyset.page([
      for (final task in tasks)
        if (_matches(filter, task)) task,
    ], page),
  );

  static bool _matches(TaskFilter filter, Task task) =>
      _all(filter.status, (c) => c.values.contains(task.status)) &&
      _all(
        filter.priority,
        (c) => c.op == FilterOp.gte ? task.priority >= c.values.single : task.priority <= c.values.single,
      ) &&
      _all(filter.title, (c) => task.title.startsWith(c.values.single));

  static bool _all<V>(Filter<V>? filter, bool Function(Condition<V> condition) test) =>
      filter == null || filter.conditions.every(test);
}
// #enddocregion store

// #docregion handler
/// Gives one page of tasks. The engine signs the cursors and writes the `Link` header.
final class ListTasksHandler extends ActionHandler<IncomingListTasks> {
  /// Makes the handler.
  const ListTasksHandler(this.tasks);

  /// The store.
  final TaskStore tasks;

  @override
  Future<Reply> handle(IncomingListTasks incoming, RequestContext ctx) async =>
      Reply.from(await tasks.list(incoming.page, incoming.filter), (page) => Reply.page(Task.contract, page));
}
// #enddocregion handler

// #docregion app
/// The dependencies of the recipe: the store and the keys that sign the cursors.
final class TasksDeps {
  /// Makes the dependencies.
  const TasksDeps({required this.tasks, required this.cursorKeys});

  /// The store of the tasks.
  final TaskStore tasks;

  /// The secret keys of the cursors. The first key signs, and each key verifies. Each key has 32 bytes or more.
  final List<String> cursorKeys;
}

/// The routes of the recipe.
final taskRoutes = <Route<Object?, TasksDeps>>[
  Route<IncomingListTasks, TasksDeps>.of(listTasks, (deps) => ListTasksHandler(deps.tasks)),
];

/// Builds the app from the [root]. The runtimes, the tests and the `cadence` command use this function.
///
/// The function does no I/O. If the root has no cursor key, the result is a `Fail`. The routes need no [auth].
Checked<App<TasksDeps, TasksDeps>> buildTasksApp(
  TasksDeps root, {
  Authenticator<TasksDeps>? auth,
  SecurityPolicy security = const SecurityPolicy.strict(),
  LogPolicy? logs,
}) => App.build<TasksDeps, TasksDeps>(
  routes: taskRoutes,
  root: root,
  work: const UnitOfWork.none(reason: 'the tasks are in memory'),
  paging: PagingPolicy(keys: root.cursorKeys),
  authenticator: auth,
  security: security,
  observability: logs == null ? const Observability.stdout() : Observability(logs: logs),
);
// #enddocregion app

/// The key of the cursors for the tooling, the tests and `cadence dev`. Do not use it in production.
const devCursorKey = 'cookbook-dev-key-for-cursors-only-00000';

/// Makes the root of the tooling commands, for example `cadence check`. It does no I/O.
TasksDeps toolingRoot() => TasksDeps(tasks: MemoryTaskStore(), cursorKeys: const [devCursorKey]);

/// Makes the root of `cadence dev`: 50 tasks in memory.
TasksDeps devRoot() => TasksDeps(tasks: MemoryTaskStore(sampleTasks()), cursorKeys: const [devCursorKey]);

/// Gives 50 tasks, for `cadence dev` and `bin/server.dart`.
List<Task> sampleTasks() => [
  for (var i = 1; i <= 50; i++)
    Task(
      id: 'tsk_${i.toString().padLeft(2, '0')}',
      title: 'Task ${i.toString().padLeft(2, '0')}',
      status: i.isEven ? TaskStatus.done : TaskStatus.open,
      priority: i % 5 + 1,
    ),
];
