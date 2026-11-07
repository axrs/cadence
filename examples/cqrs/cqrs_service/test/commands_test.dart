/// Tests the command handlers of the write side with `MkApp`.
///
/// Each test sends a command, and checks the reply, the write model and the event `TaskChanged`. `MkApp` delivers
/// the events after the response, as the engine does.
library;

import 'package:cadence/cadence.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:cqrs_contracts/cqrs_contracts.dart';
import 'package:cqrs_service/cqrs_service.dart';
import 'package:test/test.dart';

void main() {
  /// A new database for each test.
  late TodoDatabase database;

  /// The routes and the effects of the service on [database], with no unit of work.
  late MkApp<TodoDeps> app;

  setUp(() {
    database = TodoDatabase();
    app = MkApp(
      routes: todoRoutes,
      dependencies: TodoDeps.on(database, now: database.now),
      effects: EffectHandling(registry: todoEffects),
    );
  });

  /// Sends `CreateTask` with the [title].
  Future<MkResponse> create(String title) => app.send(MkRequest.post('/tasks', data: {'title': title}));

  /// Sends `UpdateTask`. The default `If-Match: *` matches each version.
  Future<MkResponse> update(String id, {required String title, required bool done, String ifMatch = '*'}) =>
      app.send(MkRequest(HttpMethod.put, '/tasks/$id', data: {'title': title, 'done': done}).ifMatch(ifMatch));

  /// Sends `DeleteTask` with no `If-Match`.
  Future<MkResponse> delete(String id) => app.send(MkRequest(HttpMethod.delete, '/tasks/$id'));

  /// Gives the task [id] from the write model, or `null`.
  Future<Task?> task(String id) async => (await TaskStore(database).find(id)).valueOrNull;

  /// Matches the event `TaskChanged` that the engine delivered after the response.
  Matcher event(TaskChange change, int version, {String? title, bool? done}) =>
      isRecordedEffect<TaskChanged>(delivery: EffectDelivery.outbox, eager: true, status: EffectStatus.delivered)
          .having((e) => e.change, 'change', change)
          .having((e) => e.version, 'version', version)
          .having((e) => e.title, 'title', title)
          .having((e) => e.done, 'done', done);

  test('CreateTask gives 202 with the version 1, and records the event created', () async {
    final res = await create('  Buy milk ');
    expect(res, hasStatus(202));
    expect(res, hasHeader('location', ['/tasks/tsk_1']));
    expect(res, hasContract(OutgoingChange.contract, const OutgoingChange(taskId: 'tsk_1', version: 1)));
    expect(res.effects, orderedEquals([event(.created, 1, title: 'Buy milk', done: false)]));
    expect(await task('tsk_1'), const Task(id: 'tsk_1', title: 'Buy milk', done: false, version: 1));
  });

  test('UpdateTask gives 202 with the next version, and records the event updated', () async {
    await create('Buy milk');
    final res = await update('tsk_1', title: 'Buy oat milk', done: true, ifMatch: '"tsk_1.1"');
    expect(res, hasContract(OutgoingChange.contract, const OutgoingChange(taskId: 'tsk_1', version: 2)));
    expect(res.effects, orderedEquals([event(.updated, 2, title: 'Buy oat milk', done: true)]));
    expect(await task('tsk_1'), const Task(id: 'tsk_1', title: 'Buy oat milk', done: true, version: 2));
  });

  test('DeleteTask gives 202 with the next version, and records the event deleted', () async {
    await create('Buy milk');
    final res = await delete('tsk_1');
    expect(res, hasContract(OutgoingChange.contract, const OutgoingChange(taskId: 'tsk_1', version: 2)));
    expect(res.effects, orderedEquals([event(.deleted, 2)]));
    expect(await task('tsk_1'), isNull);
  });

  group('a rejected command records no event, and the write model does not change', () {
    test('a title that is not valid gives 400', () async {
      final res = await create('   ');
      expect(res, allOf(hasIssue(pointer: '/body/title'), hasNoEffects));
      expect(await task('tsk_1'), isNull);
    });

    test('a task that is not there gives 404', () async {
      expect(await update('tsk_9', title: 'x', done: false), allOf(hasIssue(code: 'cadence.not_found'), hasNoEffects));
      expect(await delete('tsk_9'), allOf(hasIssue(code: 'cadence.not_found'), hasNoEffects));
    });

    test('a new title for a task that is done gives 409', () async {
      await create('Buy milk');
      await update('tsk_1', title: 'Buy milk', done: true);
      final res = await update('tsk_1', title: 'Buy tea', done: true);
      expect(res, allOf(hasIssue(code: 'cadence.conflict', pointer: '/body/title'), hasNoEffects));
      expect((await task('tsk_1'))?.version, 2);
    });

    test('an old ETag gives 412, and UpdateTask with no If-Match gives 428', () async {
      await create('Buy milk');
      await update('tsk_1', title: 'Buy oat milk', done: false);
      expect(await update('tsk_1', title: 'x', done: false, ifMatch: '"tsk_1.1"'), allOf(hasStatus(412), hasNoEffects));
      final res = await app.send(MkRequest(HttpMethod.put, '/tasks/tsk_1', data: {'title': 'x', 'done': false}));
      expect(res, allOf(hasStatus(428), hasNoEffects));
      expect((await task('tsk_1'))?.title, 'Buy oat milk');
    });
  });
}
