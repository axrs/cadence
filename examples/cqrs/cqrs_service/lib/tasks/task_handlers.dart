/// The command handlers of the write side.
///
/// Each handler changes the write model and records the event `TaskChanged` with [accepted]. A handler does not
/// read or write the read model. The projector changes the read model later, from the event.
///
/// A handler gets its store from `TodoDeps` in the static function `_create` of its route. `UpdateTask` and
/// `DeleteTask` are resource handlers: the engine calls `load`, checks `If-Match` against `etag`, and only then
/// calls `handleFound`.
library;

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cqrs_contracts/cqrs_contracts.dart';

import '../todo_deps.dart';
import 'task_store.dart';

/// Makes a task, and records `TaskChanged` with the change `created`.
///
/// The reply is `202` with the id and the version 1. The handler does not throw.
final class CreateTaskHandler extends ActionHandler<IncomingCreateTask> {
  /// Makes the handler with the store of the write model.
  CreateTaskHandler(this._tasks);

  /// The write model, in the transaction of the request.
  final TaskStore _tasks;

  /// The route of `CreateTask`.
  static const route = Route<IncomingCreateTask, TodoDeps>.of(createTask, _create);

  /// Makes the handler for each request, with the dependencies of its unit of work.
  static CreateTaskHandler _create(TodoDeps deps) => CreateTaskHandler(deps.tasks);

  @override
  Future<Reply> handle(IncomingCreateTask incoming, RequestContext ctx) async =>
      switch (await _tasks.create(incoming.title)) {
        Fail(:final issues) => Reply.reject(issues),
        Pass(value: final task) => accepted(task, .created, ctx),
      };
}

/// Gives the lookup of the task of a command: `404` if the write model has no task [id].
Future<Lookup<Task>> loadTask(TaskStore tasks, String id) async => switch (await tasks.find(id)) {
  Fail(:final issues) => Lookup.failed(issues),
  Pass(value: null) => Lookup.missing(kind: NotFound('task', id: id)),
  Pass(value: final Task task) => Lookup.found(task),
};

/// Replaces the title and the state of a task, and records `TaskChanged` with the change `updated`.
///
/// The engine checks `If-Match` against the version of the write model before `handleFound`. No `If-Match` gives
/// `428`, and an old tag gives `412`. The handler checks the request against the write model. It does not throw:
///
/// - If there is no task, the reply is `404`.
/// - If the task is done and the title is different, the reply is `409` at `/body/title`.
/// - Else the reply is `202` with the next version.
final class UpdateTaskHandler extends ResourceHandler<IncomingUpdateTask, Task> {
  /// Makes the handler with the store of the write model.
  UpdateTaskHandler(this._tasks);

  /// The write model, in the transaction of the request.
  final TaskStore _tasks;

  /// The route of `UpdateTask`.
  static const route = Route<IncomingUpdateTask, TodoDeps>.of(updateTask, _create);

  /// Makes the handler for each request, with the dependencies of its unit of work.
  static UpdateTaskHandler _create(TodoDeps deps) => UpdateTaskHandler(deps.tasks);

  @override
  Future<Lookup<Task>> load(IncomingUpdateTask incoming, RequestContext ctx) => loadTask(_tasks, incoming.taskId);

  @override
  String etag(Task resource) => taskEtag(resource.id, resource.version);

  @override
  Future<Reply> handleFound(IncomingUpdateTask incoming, Task resource, RequestContext ctx) async {
    if (resource.done && incoming.title != resource.title) {
      return Reply.fail(
        const Conflict(reason: 'task_done'),
        at: IssuePath.body / 'title',
        hint: const Because('a task that is done keeps its title'),
      );
    }
    final next = resource.next(title: incoming.title, done: incoming.done);
    return switch (await _tasks.save(next)) {
      Fail(:final issues) => Reply.reject(issues),
      Pass() => accepted(next, .updated, ctx),
    };
  }
}

/// Deletes a task, and records `TaskChanged` with the change `deleted`.
///
/// If the request has `If-Match`, the engine checks it against the version of the write model. If there is no
/// task, the reply is `404`. Else the reply is `202` with the version of the deletion. The handler does not throw.
final class DeleteTaskHandler extends ResourceHandler<IncomingDeleteTask, Task> {
  /// Makes the handler with the store of the write model.
  DeleteTaskHandler(this._tasks);

  /// The write model, in the transaction of the request.
  final TaskStore _tasks;

  /// The route of `DeleteTask`.
  static const route = Route<IncomingDeleteTask, TodoDeps>.of(deleteTask, _create);

  /// Makes the handler for each request, with the dependencies of its unit of work.
  static DeleteTaskHandler _create(TodoDeps deps) => DeleteTaskHandler(deps.tasks);

  @override
  Future<Lookup<Task>> load(IncomingDeleteTask incoming, RequestContext ctx) => loadTask(_tasks, incoming.taskId);

  @override
  String etag(Task resource) => taskEtag(resource.id, resource.version);

  @override
  Future<Reply> handleFound(IncomingDeleteTask incoming, Task resource, RequestContext ctx) async =>
      switch (await _tasks.remove(resource.id)) {
        Fail(:final issues) => Reply.reject(issues),
        // The next version of the task keeps its title and its state.
        // ignore: avoid-passing-self-as-argument
        Pass() => accepted(resource.next(title: resource.title, done: resource.done), .deleted, ctx),
      };
}

/// Records the event of the [change] to [task], writes the line `task.changed` to the log, and gives the `202` reply.
///
/// The engine adds the event to the outbox in the unit of work of the request. If the request fails, the event is
/// discarded with the change of the write model.
Reply accepted(Task task, TaskChange change, RequestContext ctx) {
  final deleted = change == .deleted;
  ctx.effects.record(
    TaskChanged(
      taskId: task.id,
      change: change,
      version: task.version,
      title: deleted ? null : task.title,
      done: deleted ? null : task.done,
    ),
  );
  ctx.logger.info('task.changed', fields: {'taskId': task.id, 'change': change.name, 'taskVersion': task.version});
  return Reply.accepted(
    payload: OutgoingChange.contract.of(OutgoingChange(taskId: task.id, version: task.version)),
    monitor: Uri.parse('/tasks/${task.id}'),
  );
}
