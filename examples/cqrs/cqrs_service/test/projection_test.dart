/// Tests the read side: the projector, `GetTask` and `ListTasks`.
///
/// The work after the response waits for `settle`. Thus a test can read the read model before the projection, and
/// then after it.
library;

import 'package:cadence/cadence.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:cqrs_contracts/cqrs_contracts.dart';
import 'package:cqrs_service/cqrs_service.dart';
import 'package:test/test.dart';

void main() {
  /// A new database for each test.
  late TodoDatabase database;

  /// The routes and the effects of the service on [database]. The deliveries wait for `settle`.
  late MkApp<TodoDeps> app;

  setUp(() {
    database = TodoDatabase();
    // The work after the response waits for `settle`. Thus a test sees the read model before the projection.
    app = MkApp(
      routes: todoRoutes,
      deps: TodoDeps.on(database, now: database.now),
      effects: EffectHandling(registry: todoEffects),
      afterResponse: .deferred,
    );
  });

  /// Sends `CreateTask` with the [title].
  Future<MkResponse> create(String title) => app.send(MkRequest.post('/tasks', data: {'title': title}));

  /// Sends `GetTask`, with `minVersion` and `If-None-Match` if they are not `null`.
  Future<MkResponse> get(String id, {int? minVersion, String? ifNoneMatch}) {
    var request = MkRequest.get('/tasks/$id');
    if (minVersion != null) request = request.query('minVersion', minVersion);
    if (ifNoneMatch != null) request = request.header('if-none-match', ifNoneMatch);
    return app.send(request);
  }

  /// Matches a `200` with the task `tsk_1` at [version], and its `ETag`.
  Matcher task(String title, int version, {bool done = false}) => allOf(
    hasStatus(200),
    hasHeader('etag', ['"tsk_1.$version"']),
    hasContract(OutgoingTask.contract, OutgoingTask(taskId: 'tsk_1', title: title, done: done, version: version)),
  );

  test('a new task is in the read model only after the projector applies its event', () async {
    await create('Buy milk');
    expect(await get('tsk_1'), hasIssue(code: 'cadence.not_found'));
    await app.settle();
    expect(await get('tsk_1'), task('Buy milk', 1));
  });

  test('a query with minVersion gives 503 with Retry-After until the projection has the version', () async {
    await create('Buy milk');
    final early = await get('tsk_1', minVersion: 1);
    expect(early, allOf(hasStatus(503), hasIssue(code: 'cadence.unavailable', pointer: '/query/minVersion')));
    expect(early, hasHeader('retry-after', ['1']));
    await app.settle();
    expect(await get('tsk_1', minVersion: 1), task('Buy milk', 1));
  });

  test('a query with the old ETag gives 304 until the projection applies the update', () async {
    await create('Buy milk');
    await app.settle();
    final update = MkRequest(HttpMethod.put, '/tasks/tsk_1', data: {'title': 'Buy milk', 'done': true});
    expect(await app.send(update.ifMatch('"tsk_1.1"')), hasStatus(202));
    expect(await get('tsk_1', ifNoneMatch: '"tsk_1.1"'), hasStatus(304));
    await app.settle();
    expect(await get('tsk_1', ifNoneMatch: '"tsk_1.1"'), task('Buy milk', 2, done: true));
  });

  test('a delete removes the task from the read model after the projection', () async {
    await create('Buy milk');
    await app.settle();
    expect(await app.send(MkRequest(HttpMethod.delete, '/tasks/tsk_1')), hasStatus(202));
    expect(await get('tsk_1'), task('Buy milk', 1));
    await app.settle();
    expect(await get('tsk_1'), hasIssue(code: 'cadence.not_found'));
    expect(await get('tsk_1', minVersion: 2), hasIssue(code: 'cadence.not_found'));
  });

  test('the relay projects an event that the engine did not deliver after the response', () async {
    await create('Buy milk');
    final report = await app.relay(eagerGrace: .zero).runOnce();
    expect(report.valueOrNull?.delivered, 1);
    expect(await get('tsk_1'), task('Buy milk', 1));
  });

  test('ListTasks gives the tasks of the read model by title, a page at a time', () async {
    for (final title in ['Cook', 'Buy milk', 'Answer mail']) {
      await create(title);
    }
    await app.settle();
    List<Object?> titles(MkResponse res) => [
      for (final item in (res.data! as Map<String, Object?>)['items']! as List<Object?>)
        (item! as Map<String, Object?>)['title'],
    ];
    final first = await app.send(MkRequest.get('/tasks').query('limit', 2));
    expect(titles(first), ['Answer mail', 'Buy milk']);
    final next = ((first.data! as Map<String, Object?>)['page']! as Map<String, Object?>)['next']! as String;
    final second = await app.send(MkRequest.get('/tasks').query('limit', 2).query('cursor', next));
    expect(titles(second), ['Cook']);
  });

  group('TaskProjector', () {
    late TaskViewStore views;
    const projector = TaskProjector.new;

    setUp(() => views = TaskViewStore(database));

    EffectContext context(String effectId) => EffectContext(
      effectId: EffectId(effectId),
      type: 'TaskChanged',
      requestId: const RequestId('req_1'),
      recordedAt: DateTime.utc(2026),
    );

    const created = TaskChanged(taskId: 'tsk_1', change: .created, version: 1, title: 'a', done: false);
    const updated = TaskChanged(taskId: 'tsk_1', change: .updated, version: 2, title: 'b', done: true);

    Future<TaskView?> view() async => (await views.find('tsk_1')).valueOrNull;

    test('a replayed event changes nothing', () async {
      await projector(views).apply(created, context('e1'));
      await projector(views).apply(updated, context('e2'));
      expect(await projector(views).apply(created, context('e1')), isPass());
      expect((await view())?.title, 'b');
    });

    test('an event with an old version changes nothing, and the projector records its effect id', () async {
      await projector(views).apply(updated, context('e2'));
      expect(await projector(views).apply(created, context('e3')), isPass());
      expect((await view())?.version, 2);
      expect((await views.wasProjected('e3')).valueOrNull, isTrue);
    });
  });
}
