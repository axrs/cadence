/// The write model of the to-do service: the tasks and their store.
///
/// Only the command handlers use the write model. The query handlers read the views of `read/task_views.dart`
/// in its place.
library;

import 'package:cadence_contract/cadence_contract.dart';

import '../todo_database.dart';

/// A task, as the write model keeps it. Only the command handlers read and write it.
final class Task {
  /// Makes the task.
  const Task({required this.id, required this.title, required this.done, required this.version});

  /// The public id, for example `tsk_1`.
  final String id;

  /// The title.
  final String title;

  /// Whether the task is done.
  final bool done;

  /// The version. The first version is 1, and each change adds 1.
  final int version;

  /// Gives the next version of the task, with the [title] and the [done] state.
  Task next({required String title, required bool done}) =>
      Task(id: id, title: title, done: done, version: version + 1);

  @override
  bool operator ==(Object other) =>
      other is Task && other.id == id && other.title == title && other.done == done && other.version == version;

  @override
  int get hashCode => Object.hash(id, title, done, version);

  @override
  String toString() => 'Task($id, v$version)';
}

/// Gives the `ETag` of the version [version] of the task [id], for example `"tsk_1.2"`.
///
/// The write side and the read side give the same tag for the same version. Thus a client can send the tag of a
/// query in `If-Match` of a command.
String taskEtag(String id, int version) => '"$id.$version"';

/// The store of the write model, on the table `tasks` of a `TodoTables`.
///
/// The methods do not throw.
final class TaskStore {
  /// Makes the store on the tables of a transaction or a database.
  const TaskStore(this._tables);

  /// The table of the tasks.
  static const _table = 'tasks';

  /// The table of the counters. Its row `tasks` keeps the number of the last task.
  static const _sequence = 'sequence';

  /// The rows of the transaction of the request.
  final TodoTables _tables;

  /// Gives the task [id], or `null` if there is no task.
  Future<Checked<Task?>> find(String id) async => Pass(_tables.read<Task>(_table, id));

  /// Makes a task that is not done, with the next id and the version 1.
  Future<Checked<Task>> create(String title) async {
    final number = (_tables.read<int>(_sequence, _table) ?? 0) + 1;
    _tables.write(_sequence, _table, number);
    final task = Task(id: 'tsk_$number', title: title, done: false, version: 1);
    _tables.write(_table, task.id, task);
    return Pass(task);
  }

  /// Puts the [task] in place of the task with the same id.
  Future<Checked<void>> save(Task task) async {
    _tables.write(_table, task.id, task);
    return Checked.ok;
  }

  /// Removes the task [id].
  Future<Checked<void>> remove(String id) async {
    _tables.write(_table, id, null);
    return Checked.ok;
  }
}
