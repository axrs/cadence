import 'package:cadence/cadence.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:cookbook_list_with_cursors/app.dart';
import 'package:cookbook_list_with_cursors/contracts.dart';
import 'package:test/test.dart';

/// Gives the ids of the items of the page in [response].
List<String> idsOf(MkResponse response) => [
  for (final item in (response.data! as Map)['items'] as List) (item as Map)['id'] as String,
];

/// Gives the `next` cursor of the page in [response], or `null` on the last page.
String? nextOf(MkResponse response) => ((response.data! as Map)['page'] as Map)['next'] as String?;

void main() {
  final store = InMemoryTaskStore();
  final app = MkApp<TasksDeps>(
    routes: taskRoutes,
    dependencies: TasksDeps(tasks: store, cursorKeys: const [devCursorKey]),
    work: const UnitOfWork.none(reason: 'the tasks are in memory'),
  );

  List<Task> tasks(int count) => [
    for (var i = 0; i < count; i++)
      // The test gives the tasks the first two statuses in turn.
      // ignore: avoid-enum-values-by-index
      Task(id: 'tsk_$i', title: 'Task ${i % 7}', status: .values[i % 2], priority: i % 5 + 1),
  ];

  // #docregion pagination
  test('ListTasks keeps the paging contract, for each sort and each direction', () async {
    await expectPagination(
      app,
      listTasks,
      seed: (count) => store.tasks
        ..clear()
        ..addAll(tasks(count)),
    );
  });
  // #enddocregion pagination

  // #docregion walk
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
        if (task.status == .open) task.id,
    ];
    expect(seen, unorderedEquals(open));
  });
  // #enddocregion walk

  test('the filters keep only the tasks that agree with each condition', () async {
    store.tasks
      ..clear()
      ..addAll(const [
        Task(id: 'tsk_1', title: 'Buy milk', status: .open, priority: 1),
        Task(id: 'tsk_2', title: 'Buy bread', status: .done, priority: 2),
        Task(id: 'tsk_3', title: 'Call Ana', status: .open, priority: 4),
      ]);
    final response = await app.send(
      MkRequest.get(
        '/tasks',
      ).query('filter[title][prefix]', 'Buy').query('filter[priority][lte]', '2').query('sort', '-title'),
    );
    expect(idsOf(response), ['tsk_1', 'tsk_2']);
  });

  // #docregion issues
  test('an unknown filter, an operator that the field does not have, and an unknown sort get 422', () async {
    final typo = await app.send(MkRequest.get('/tasks').query('filter[state]', 'open'));
    expect(typo, hasIssue(code: 'cadence.unknown_field', pointer: '/query/filter/state'));
    final op = await app.send(MkRequest.get('/tasks').query('filter[title][eq]', 'Buy milk'));
    expect(op, allOf(hasProblem(status: 422), hasIssue(code: 'cadence.not_one_of')));
    final sort = await app.send(MkRequest.get('/tasks').query('sort', 'status'));
    expect(sort, hasIssue(code: 'cadence.not_one_of', pointer: '/query/sort/0'));
  });
  // #enddocregion issues
}
