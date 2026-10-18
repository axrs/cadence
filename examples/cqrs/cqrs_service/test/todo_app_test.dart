/// Tests the whole app as `buildTodoApp` makes it: the transactions, the outbox and the work after the response.
///
/// The tests call `App.handle` and then the work after the response, in the same sequence as the server.
library;

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:cqrs_service/cqrs_service.dart';
import 'package:test/test.dart';

void main() {
  /// A new database for each test.
  late TodoDatabase database;

  /// The app of `buildTodoApp` on [database].
  late App<TodoDatabase, TodoDeps> app;

  setUp(() {
    database = TodoDatabase();
    app = buildTodoApp(
      database,
      observability: Observability(logs: LogPolicy.json(write: (_) {})),
    ).valueOrNull!;
  });

  /// Sends the [request], and runs the work after the response, as the server does.
  Future<MkResponse> send(MkRequest request) async {
    final handled = await app.handle(request.toRaw(codecs: app.codecs).valueOrNull!);
    await handled.afterResponse?.call();
    return MkResponse.read(handled, codecs: app.codecs);
  }

  /// Gives the type and the state of each entry of the outbox, in the sequence of the record times.
  List<(String, OutboxStatus)> outbox() => [
    for (final row in TodoOutboxStore(database, now: database.now).rows) (row.envelope.type, row.status),
  ];

  test('the app builds with no warnings', () {
    expect(app.warnings, isEmpty);
  });

  test('a command commits the task and its event, and the projection follows after the response', () async {
    expect(await send(MkRequest.post('/tasks', data: {'title': 'Buy milk'})), hasStatus(202));
    expect(database.read<Task>('tasks', 'tsk_1')?.title, 'Buy milk');
    expect(outbox(), [('TaskChanged', OutboxStatus.delivered)]);
    expect(database.read<TaskView>('task_views', 'tsk_1')?.version, 1);
  });

  test('a rejected command adds no event to the outbox', () async {
    expect(await send(MkRequest(HttpMethod.delete, '/tasks/tsk_1')), hasStatus(404));
    expect(outbox(), isEmpty);
  });

  group('TodoDatabase', () {
    test('a rollback drops the writes', () async {
      final transaction = database.begin()..write('tasks', 'a', 1);
      await transaction.rollback();
      expect(database.read<int>('tasks', 'a'), isNull);
    });

    test('a commit after an other commit to the same row gives Conflict, and changes nothing', () async {
      final first = database.begin()..write('tasks', 'a', 1);
      final second = database.begin()..write('tasks', 'a', 2);
      expect(await first.commit(), isPass());
      expect(await second.commit(), isFail(contains(isA<Issue>().having((i) => i.kind, 'kind', isA<Conflict>()))));
      expect(database.read<int>('tasks', 'a'), 1);
    });

    test('two commits to different rows both pass', () async {
      final first = database.begin()..write('tasks', 'a', 1);
      final second = database.begin()..write('tasks', 'b', 2);
      expect(await first.commit(), isPass());
      expect(await second.commit(), isPass());
      expect(database.all<int>('tasks'), unorderedEquals([1, 2]));
    });
  });
}
