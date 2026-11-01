/// The read model of the to-do service: the views of the tasks and their store.
///
/// The projector writes the views, and the query handlers read them. A view keeps only what a query shows.
library;

import 'package:cadence_contract/cadence_contract.dart';
import 'package:cqrs_contracts/cqrs_contracts.dart';

import '../todo_database.dart';

/// A task, as the read model keeps it. Only the projector writes it, and only the query handlers read it.
///
/// A deleted task stays as a view with [deleted] set. Thus an old event cannot make the task again.
final class TaskView {
  /// Makes the view.
  const TaskView({
    required this.id,
    required this.title,
    required this.done,
    required this.version,
    this.deleted = false,
  });

  /// The public id.
  final String id;

  /// The title.
  final String title;

  /// Whether the task is done.
  final bool done;

  /// The version of the last event that the projector applied.
  final int version;

  /// Whether the task is deleted. A query does not show a deleted task.
  final bool deleted;

  /// Gives the public form of the view.
  OutgoingTask toOutgoing() => OutgoingTask(taskId: id, title: title, done: done, version: version);
}

/// The store of the read model, on the tables `task_views` and `projected` of a `TodoTables`.
///
/// The table `projected` keeps the effect id of each event that the projector applied. The methods do not throw.
final class TaskViewStore {
  /// Makes the store on the tables of a transaction or a database.
  const TaskViewStore(this._tables);

  /// The table of the views.
  static const _views = 'task_views';

  /// The table of the effect ids that the projector applied.
  static const _projected = 'projected';

  /// The rows of the transaction of the request or of the delivery.
  final TodoTables _tables;

  /// Gives the view of the task [id], or `null` if the projector did not apply an event of the task. A deleted task
  /// has a view.
  Future<Checked<TaskView?>> find(String id) async => Pass(_tables.read<TaskView>(_views, id));

  /// Whether the projector applied the event [effectId].
  Future<Checked<bool>> wasProjected(String effectId) async => Pass(_tables.read<bool>(_projected, effectId) ?? false);

  /// Puts the [view], and records that the projector applied the event [effectId].
  Future<Checked<void>> put(TaskView view, {required String effectId}) async {
    _tables
      ..write(_views, view.id, view)
      ..write(_projected, effectId, true);
    return Checked.ok;
  }

  /// Records that the projector applied the event [effectId], with no change to a view.
  Future<Checked<void>> skip(String effectId) async {
    _tables.write(_projected, effectId, true);
    return Checked.ok;
  }

  /// Gives the page of the tasks that are not deleted, that [request] asks for.
  ///
  /// The tasks are sorted by the title, and then by the id. A forward cursor starts after its keys, and a backward
  /// cursor stops before its keys.
  Future<Checked<Page<TaskView>>> list(PageRequest<TaskSort> request) async {
    final descending = request.sort.firstOrNull?.descending ?? false;
    List<Object?> keys(TaskView view) => [view.title, view.id];
    int compare(List<Object?> a, List<Object?> b) {
      final order = '${a[0] ?? ''}'.compareTo('${b[0] ?? ''}');
      final result = order != 0 ? order : '${a[1] ?? ''}'.compareTo('${b[1] ?? ''}');
      return descending ? -result : result;
    }

    final sorted = _tables.all<TaskView>(_views).where((view) => !view.deleted).toList()
      ..sort((a, b) => compare(keys(a), keys(b)));
    var start = 0;
    var end = sorted.length;
    switch (request.cursor) {
      case Cursor(direction: PageDirection.forward, keys: final after):
        start = sorted.indexWhere((view) => compare(keys(view), after) > 0);
        if (start < 0) start = sorted.length;
        end = (start + request.limit).clamp(0, sorted.length);
      case Cursor(direction: PageDirection.backward, keys: final before):
        end = sorted.indexWhere((view) => compare(keys(view), before) >= 0);
        if (end < 0) end = sorted.length;
        start = (end - request.limit).clamp(0, end);
      case null:
        end = request.limit.clamp(0, sorted.length);
    }
    final found = sorted.sublist(start, end);
    return Pass(
      Page(
        items: found,
        request: request,
        next: end < sorted.length && found.isNotEmpty ? keys(found.last) : null,
        prev: start > 0 && found.isNotEmpty ? keys(found.first) : null,
      ),
    );
  }
}
