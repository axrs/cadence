/// The query handlers of the read side. They read only the read model.
///
/// The projector writes the read model after the response to a command. Thus, for a short time, a query can give
/// the old version of a task. `GetTask` lets a client wait for its own change with `minVersion`.
library;

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cqrs_contracts/cqrs_contracts.dart';

import '../tasks/task_store.dart';
import '../todo_deps.dart';
import 'task_views.dart';

/// Gives a task from the read model, with its `ETag`.
///
/// The engine gives `304` if `If-None-Match` has the current `ETag`. The handler does not throw:
///
/// - If the read model has an older version than `minVersion`, the reply is `503` with `Retry-After: 1`.
/// - If the read model has no task, or the task is deleted, the reply is `404`.
/// - Else the reply is `200` with the task.
final class GetTaskHandler extends ResourceHandler<IncomingGetTask, TaskView> {
  /// Makes the handler with the store of the read model.
  GetTaskHandler(this._views);

  /// The read model, in the transaction of the request.
  final TaskViewStore _views;

  /// The route of `GetTask`.
  static const route = Route<IncomingGetTask, TodoDeps>.of(getTask, _create);

  /// Makes the handler for each request, with the dependencies of its unit of work.
  static GetTaskHandler _create(TodoDeps deps) => GetTaskHandler(deps.views);

  @override
  Future<Lookup<TaskView>> load(IncomingGetTask incoming, RequestContext ctx) async {
    final TaskView? view;
    switch (await _views.find(incoming.taskId)) {
      case Fail(:final issues):
        return Lookup.failed(issues);
      case Pass(:final value):
        view = value;
    }
    if (incoming.minVersion case final minimum? when (view?.version ?? 0) < minimum) {
      return Lookup.failed(
        Issues.single(
          const Unavailable(retryAfter: Duration(seconds: 1)),
          at: IssuePath.query / 'minVersion',
          hint: Because('the read model has version ${view?.version ?? 0} of the task, not version $minimum yet'),
        ),
      );
    }
    if (view == null || view.deleted) return Lookup.missing(kind: NotFound('task', id: incoming.taskId));
    return Lookup.found(view);
  }

  @override
  String etag(TaskView resource) => taskEtag(resource.id, resource.version);

  @override
  Future<Reply> handleFound(IncomingGetTask incoming, TaskView resource, RequestContext ctx) async =>
      Reply.ok(OutgoingTask.contract.of(resource.toOutgoing()));
}

/// Lists the tasks of the read model, a page at a time. The handler does not throw.
final class ListTasksHandler extends ActionHandler<IncomingListTasks> {
  /// Makes the handler with the store of the read model.
  ListTasksHandler(this._views);

  /// The read model, in the transaction of the request.
  final TaskViewStore _views;

  /// The route of `ListTasks`.
  static final route = Route<IncomingListTasks, TodoDeps>.of(listTasks, _create);

  /// Makes the handler for each request, with the dependencies of its unit of work.
  static ListTasksHandler _create(TodoDeps deps) => ListTasksHandler(deps.views);

  @override
  Future<Reply> handle(IncomingListTasks incoming, RequestContext ctx) async => Reply.from(
    await _views.list(incoming.page),
    (page) => Reply.page(OutgoingTask.contract, page.map((view) => view.toOutgoing())),
  );
}
