# A list with filters and cursors

Give a long list one page at a time, with filters and a sort that the client chooses, and cursors that stay correct
when items change. This page describes cadence 0.1, a pre-release. The code is in
[`examples/cookbook/list_with_cursors`](../../examples/cookbook/list_with_cursors).

## The problem

A client wants the open tasks with a high priority, sorted by title, 20 at a time. An offset (`?page=3`) skips or
repeats a task when a task is added or deleted between two requests. A client must not invent a filter or a sort
that the store cannot do, and must not change a cursor.

## The solution

- `Paging.cursor` declares the sorts, the default sort, the tie-breaker and the limits. `r.page` reads `limit`,
  `sort` and `cursor`.
- A `FilterSet` declares each filter field and its operators. `r.filters` reads `filter[field][op]=value`.
- The store gives a `Page`. The engine signs each cursor with the keys of `PagingPolicy`, binds it to the endpoint
  and to the query, and writes the `Link` header.
- `expectPagination` of `cadence_test` checks the contract of the pages for each sort, in each direction.

## The code

The filters and the sorts:

<!-- sample: ../../examples/cookbook/list_with_cursors/lib/contracts.dart#filters -->
```dart
/// The sorts of the list. A client gives `?sort=priority` or `?sort=-title`.
enum TaskSort {
  /// By title, from A to Z.
  title,

  /// By priority, from high to low.
  priority,
}

/// The filters of the list. Each field names its operators. An other operator gets `422`.
final class TaskFilter {
  /// Makes the filters. A filter that is `null` keeps each task.
  const TaskFilter({this.status, this.priority, this.title});

  /// `filter[status]=open` or `filter[status][in]=open,done`.
  final Filter<TaskStatus>? status;

  /// `filter[priority][lte]=2`.
  final Filter<int>? priority;

  /// `filter[title][prefix]=Buy`.
  final Filter<String>? title;

  /// The filter set of the list.
  static const set = FilterSet<TaskFilter>('TaskFilter', _read);

  static Checked<TaskFilter> _read(FilterReader f) {
    final status = f.field('status', const Choice(TaskStatus.values), ops: const {FilterOp.eq, FilterOp.in_});
    final priority = f.field('priority', const Integer(min: 1, max: 5), ops: const {FilterOp.gte, FilterOp.lte});
    final title = f.field('title', const TextRule(minLength: 1, maxLength: 64), ops: const {FilterOp.prefix});
    return f.build(() => TaskFilter(status: status(), priority: priority(), title: title()));
  }
}
```

The request and the endpoint:

<!-- sample: ../../examples/cookbook/list_with_cursors/lib/contracts.dart#request -->
```dart
/// A request for one page of tasks.
final class IncomingListTasks {
  /// Makes the request.
  const IncomingListTasks(this.page, this.filter);

  /// The limit, the sort and the cursor.
  final PageRequest<TaskSort> page;

  /// The filters.
  final TaskFilter filter;

  /// The paging rules: cursors, by priority by default, 20 tasks for each page, 100 at most.
  static const paging = Paging<TaskSort>.cursor(
    sorts: TaskSort.values,
    defaultSort: 'priority',
    tieBreaker: 'id',
    limit: 20,
    maxLimit: 100,
  );

  /// The contract of the request.
  static const contract = RequestContract<IncomingListTasks>(name: 'IncomingListTasks', read: _read);

  static Checked<IncomingListTasks> _read(RequestReader r) {
    final page = r.page(paging);
    final filter = r.filters(TaskFilter.set);
    return r.build(() => IncomingListTasks(page(), filter()));
  }
}

/// `GET /tasks`: one page of tasks, with filters and a sort.
final listTasks = Endpoint<IncomingListTasks>.get(
  '/tasks',
  name: 'ListTasks',
  incoming: IncomingListTasks.contract,
  authentication: Authentication.none,
  description: 'List the tasks, one page at a time.',
  responses: {200: ResponseSpec.page(Task.contract)},
);
```

The store and the handler. The store in memory uses `InMemoryKeyset`, which pages with the same rules as a keyset
in SQL:

<!-- sample: ../../examples/cookbook/list_with_cursors/lib/app.dart#store -->
```dart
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
```

<!-- sample: ../../examples/cookbook/list_with_cursors/lib/app.dart#handler -->
```dart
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
```

The app gives the keys of the cursors to `PagingPolicy`. Without a key, `App.build` fails, because the route has
cursor paging:

<!-- sample: ../../examples/cookbook/list_with_cursors/lib/app.dart#app -->
```dart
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
```

`bin/server.dart` reads the key from `CURSOR_KEY`. Give each instance of the service the same keys. To change a
key, put the new key first and keep the old key after it until the old cursors expire (24 hours by default).

## The tests

`expectPagination` follows the `next` cursors and then the `prev` cursors for each sort, changes a cursor, and asks
for too many items. Give it `insert` to also add items between two pages:

<!-- sample: ../../examples/cookbook/list_with_cursors/test/list_tasks_test.dart#pagination -->
```dart
test('ListTasks keeps the paging contract, for each sort and each direction', () async {
  await expectPagination(
    app,
    listTasks,
    seed: (count) => store.tasks
      ..clear()
      ..addAll(tasks(count)),
  );
});
```

A client sends the same filters with each cursor, because the cursor is bound to the query:

<!-- sample: ../../examples/cookbook/list_with_cursors/test/list_tasks_test.dart#walk -->
```dart
test('a client follows the next cursors with the same filters, and gets each open task one time', () async {
  store.tasks
    ..clear()
    ..addAll(tasks(45));
  MkRequest ask(String? cursor) {
    final request = MkRequest.get('/tasks').query('filter[status]', 'open').query('limit', '10');
    return cursor == null ? request : request.query('cursor', cursor);
  }

  final seen = <String>[];
  String? cursor;
  do {
    final response = await app.send(ask(cursor));
    expect(response.status, 200);
    seen.addAll(idsOf(response));
    cursor = nextOf(response);
  } while (cursor != null);

  final open = [
    for (final task in store.tasks)
      if (task.status == TaskStatus.open) task.id,
  ];
  expect(seen, unorderedEquals(open));
});
```

A filter or a sort that the declaration does not have is an issue, not a silent default:

<!-- sample: ../../examples/cookbook/list_with_cursors/test/list_tasks_test.dart#issues -->
```dart
test('an unknown filter, an operator that the field does not have, and an unknown sort get 422', () async {
  final typo = await app.send(MkRequest.get('/tasks').query('filter[state]', 'open'));
  expect(typo, hasIssue(code: 'cadence.unknown_field', pointer: '/query/filter/state'));
  final op = await app.send(MkRequest.get('/tasks').query('filter[title][eq]', 'Buy milk'));
  expect(op, allOf(hasProblem(status: 422), hasIssue(code: 'cadence.not_one_of')));
  final sort = await app.send(MkRequest.get('/tasks').query('sort', 'status'));
  expect(sort, hasIssue(code: 'cadence.not_one_of', pointer: '/query/sort/0'));
});
```

## Variations

- **Postgres.** Use `Keyset` and `SortColumn` of `cadence_sql` in the store, and an index for each sort with the
  tie-breaker. [Step 8 of the tutorial](../tutorial/step-08.md) has a Postgres store, and
  `cadence routes --indexes --sql <file>` writes the indexes.
- **Offset paging.** `Paging.offset` gives `?offset=`, so a client can go to a page by its number. Use it only for a
  small table: a large offset is slow, and an insert moves the items of each page after it.
- **A caller of each list.** If the endpoint has authentication, the cursor is also bound to the subject, so a
  caller cannot use the cursor of an other caller.

