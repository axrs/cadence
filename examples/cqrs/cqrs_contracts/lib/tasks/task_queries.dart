/// The queries of the read side: `GetTask` and `ListTasks`.
///
/// A query reads only the read model. For a short time after a command, a query can give the old version of a
/// task. A client that must see its own change sends `minVersion` with `GetTask`. The handlers of these endpoints
/// are in `cqrs_service/lib/read/query_handlers.dart`.
library;

import 'package:cadence_contract/cadence_contract.dart';

import 'task_rules.dart';

part 'task_queries.g.dart';

/// A task, as the read model shows it.
@OutgoingContract(name: 'OutgoingTask')
final class OutgoingTask {
  /// Makes the task.
  const OutgoingTask({required this.taskId, required this.title, required this.done, required this.version});

  /// The public id.
  @Rule(TaskRules.id)
  final String taskId;

  /// The title.
  @Rule(TaskRules.title)
  final String title;

  /// Whether the task is done.
  final bool done;

  /// The version of the task that the read model has.
  @Rule(TaskRules.version)
  final int version;

  /// The contract of the task.
  static const contract = _$OutgoingTaskContract;

  @override
  bool operator ==(Object other) =>
      other is OutgoingTask &&
      other.taskId == taskId &&
      other.title == title &&
      other.done == done &&
      other.version == version;

  @override
  int get hashCode => Object.hash(taskId, title, done, version);

  @override
  String toString() => 'OutgoingTask($taskId, v$version)';
}

/// A request for one task of the read model.
@IncomingRequest(name: 'IncomingGetTask')
final class IncomingGetTask {
  /// Makes the request.
  const IncomingGetTask({required this.taskId, this.minVersion});

  /// The public id of the task.
  @Path('taskId')
  @Rule(TaskRules.id)
  final String taskId;

  /// The oldest version that the client accepts, or `null` for each version. A command gives this version.
  @Query('minVersion')
  @Rule(TaskRules.version)
  final int? minVersion;

  /// The contract of the request: the id in the path, and `minVersion` in the query.
  static const contract = _$IncomingGetTaskContract;
}

/// `GET /tasks/:taskId`: gives a task from the read model, with its `ETag`.
///
/// The read model shows a change after the projector applies its event. Thus a query right after a command can give
/// the old version, or `404` for a new task. A client that must read its own change has two ways to wait:
///
/// - Give `minVersion` with the version of the command. If the read model has an older version, the response is
///   `503` with `Retry-After`.
/// - Give `If-None-Match` with the old `ETag`. While the read model has the old version, the response is `304`.
const getTask = Endpoint<IncomingGetTask>.get(
  '/tasks/:taskId',
  name: 'GetTask',
  incoming: IncomingGetTask.contract,
  authentication: Authentication.none,
  description: 'Get a task from the read model.',
  responses: {
    200: ResponseSpec.of(OutgoingTask.contract, headers: {'etag'}),
    304: ResponseSpec.empty(),
  },
  issues: {NotFound.info, Unavailable.info},
);

/// The fields that a client can sort the tasks by.
enum TaskSort {
  /// The title.
  title,
}

/// A request for a page of the tasks of the read model.
final class IncomingListTasks {
  /// Makes the request.
  const IncomingListTasks({required this.page});

  /// The page, its sort and its cursor.
  final PageRequest<TaskSort> page;

  /// The paging rules: a cursor, sorted by the title, and then by the id.
  static const paging = Paging<TaskSort>.cursor(
    sorts: TaskSort.values,
    defaultSort: 'title',
    tieBreaker: 'taskId',
    maxLimit: 50,
  );

  /// The contract of the request: the paging parameters in the query.
  static const contract = RequestContract<IncomingListTasks>(name: 'IncomingListTasks', read: _read);

  /// Reads the paging parameters of the query: the sort, the limit and the cursor.
  static Checked<IncomingListTasks> _read(RequestReader r) {
    final page = r.page(paging);
    return r.build(() => IncomingListTasks(page: page()));
  }
}

/// `GET /tasks`: lists the tasks of the read model, a page at a time.
final listTasks = Endpoint<IncomingListTasks>.get(
  '/tasks',
  name: 'ListTasks',
  incoming: IncomingListTasks.contract,
  authentication: Authentication.none,
  description: 'List the tasks of the read model, a page at a time.',
  responses: {200: ResponseSpec.page(OutgoingTask.contract)},
);
