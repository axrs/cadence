/// The commands of the write side: `CreateTask`, `UpdateTask` and `DeleteTask`.
///
/// A command changes a task. Its response is `202 Accepted`, because the read model shows the change only after
/// the projector applies the event `TaskChanged`. The handlers of these endpoints are in
/// `cqrs_service/lib/tasks/task_handlers.dart`.
library;

import 'package:cadence_contract/cadence_contract.dart';

import 'outgoing_change.dart';
import 'task_rules.dart';

part 'task_commands.g.dart';

/// The reason that the commands do not use idempotency keys.
const _noKeys =
    'The example keeps the write side small. The shop example shows the keys. A retried CreateTask makes a second '
    'task.';

/// A request to make a task.
final class IncomingCreateTask {
  /// Makes the request.
  const IncomingCreateTask({required this.title});

  /// The title of the new task.
  final String title;

  /// The contract of the request: the title in the body.
  static const contract = RequestContract<IncomingCreateTask>(
    name: 'IncomingCreateTask',
    read: _read,
    body: BodyRule.required,
  );

  /// The rule of the body: a JSON object with the field `title`.
  static const _body = ObjectRule<String>(_readBody);

  /// Reads the request. If the body is not valid, `build` gives each issue of the body.
  static Checked<IncomingCreateTask> _read(RequestReader r) {
    final title = r.body(_body);
    return r.build(() => IncomingCreateTask(title: title()));
  }

  /// Reads the fields of the body. An issue of a field has its pointer, for example `/body/title`.
  static Checked<String> _readBody(ObjectReader f) {
    final title = f.required('title', TaskRules.title);
    return f.build(title.call);
  }
}

/// `POST /tasks`: makes a task that is not done.
///
/// The response is `202` with the id and the version of the task. The `Location` is the query resource of the task.
/// The read model shows the task after the projector applies the event `TaskChanged`.
const createTask = Endpoint<IncomingCreateTask>.post(
  '/tasks',
  name: 'CreateTask',
  incoming: IncomingCreateTask.contract,
  authentication: Authentication.none,
  idempotency: Idempotency.notApplicable(reason: _noKeys),
  description: 'Make a task.',
  responses: changeAccepted,
);

/// A request to replace the title and the state of a task.
final class IncomingUpdateTask {
  /// Makes the request.
  const IncomingUpdateTask({required this.taskId, required this.title, required this.done});

  /// The public id of the task.
  final String taskId;

  /// The new title.
  final String title;

  /// Whether the task is done.
  final bool done;

  /// The contract of the request: the id in the path, and the fields in the body.
  static const contract = RequestContract<IncomingUpdateTask>(
    name: 'IncomingUpdateTask',
    read: _read,
    body: BodyRule.required,
  );

  /// The rule of the body: a JSON object with the fields `title` and `done`.
  static const _body = ObjectRule<({String title, bool done})>(_readBody);

  /// Reads the request: the task id of the path and the body. `build` gives each issue of the two parts together.
  static Checked<IncomingUpdateTask> _read(RequestReader r) {
    final taskId = r.path('taskId', TaskRules.id);
    final body = r.body(_body);
    return r.build(() => IncomingUpdateTask(taskId: taskId(), title: body().title, done: body().done));
  }

  /// Reads the fields of the body. An issue of a field has its pointer, for example `/body/done`.
  static Checked<({String title, bool done})> _readBody(ObjectReader f) {
    final title = f.required('title', TaskRules.title);
    final done = f.required('done', const Flag());
    return f.build(() => (title: title(), done: done()));
  }
}

/// `PUT /tasks/:taskId`: replaces the title and the state of a task.
///
/// The request must have `If-Match` with the `ETag` of the task. If it has no `If-Match`, the response is `428`. If
/// the tag is not current, the response is `412`. If there is no task, the response is `404`. A task that is done
/// keeps its title: a new title gives `409`. Else the response is `202` with the new version.
const updateTask = Endpoint<IncomingUpdateTask>.put(
  '/tasks/:taskId',
  name: 'UpdateTask',
  incoming: IncomingUpdateTask.contract,
  authentication: Authentication.none,
  description: 'Replace the title and the state of a task.',
  responses: changeAccepted,
  issues: {NotFound.info, Conflict.info, PreconditionFailed.info},
);

/// A request to delete a task. It has no body.
@IncomingRequest(name: 'IncomingDeleteTask')
final class IncomingDeleteTask {
  /// Makes the request.
  const IncomingDeleteTask({required this.taskId});

  /// The public id of the task.
  @Path('taskId')
  @Rule(TaskRules.id)
  final String taskId;

  /// The contract of the request: the id in the path.
  static const contract = _$IncomingDeleteTaskContract;
}

/// `DELETE /tasks/:taskId`: deletes a task.
///
/// If the request has `If-Match` and the tag is not current, the response is `412`. If there is no task, the
/// response is `404`. Else the response is `202` with the last version. The read model
/// removes the task after the projector applies the event.
const deleteTask = Endpoint<IncomingDeleteTask>.delete(
  '/tasks/:taskId',
  name: 'DeleteTask',
  incoming: IncomingDeleteTask.contract,
  authentication: Authentication.none,
  description: 'Delete a task.',
  responses: changeAccepted,
  issues: {NotFound.info, PreconditionFailed.info},
);
