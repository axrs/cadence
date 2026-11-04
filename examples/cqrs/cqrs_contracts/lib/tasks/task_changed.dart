/// The event `TaskChanged`.
///
/// Each command records one `TaskChanged`. The outbox keeps its Data, and the projector of the service reads it
/// back with [TaskChanged.contract]. The event is public, so other services can also read it.
library;

import 'package:cadence_contract/cadence_contract.dart';

import 'task_rules.dart';

/// The kind of a change of a task.
enum TaskChange {
  /// A command made the task.
  created,

  /// A command changed the title or the state of the task.
  updated,

  /// A command deleted the task.
  deleted,
}

/// The event that each command records when it changes a task.
///
/// The event goes through the outbox, in the same unit of work as the change of the write model. The projector
/// applies it to the read model. A projector can get the same event two times.
final class TaskChanged {
  /// Makes the event.
  const TaskChanged({required this.taskId, required this.change, required this.version, this.title, this.done});

  /// The public id of the task.
  final String taskId;

  /// The kind of the change.
  final TaskChange change;

  /// The version of the task after the change.
  final int version;

  /// The title after the change, or `null` for a deleted task.
  final String? title;

  /// Whether the task is done after the change, or `null` for a deleted task.
  final bool? done;

  /// The contract of the event.
  static const contract = Contract<TaskChanged>(name: 'TaskChanged', schema: ObjectRule(_read), toData: _toData);

  /// Reads the event from its Data, for example from the outbox. Each field that is not valid gives an issue.
  static Checked<TaskChanged> _read(ObjectReader f) {
    final taskId = f.required('taskId', TaskRules.id);
    final change = f.required('change', const Choice(TaskChange.values));
    final version = f.required('version', TaskRules.version);
    final title = f.optional('title', TaskRules.title);
    final done = f.optional('done', const Flag());
    return f.build(
      () => TaskChanged(
        taskId: taskId.value,
        change: change.value,
        version: version.value,
        title: title.value,
        done: done.value,
      ),
    );
  }

  /// Gives the Data of the event. The outbox keeps this Data until the delivery.
  static Object? _toData(TaskChanged e) => {
    'taskId': e.taskId,
    'change': e.change.name,
    'version': e.version,
    'title': ?e.title,
    'done': ?e.done,
  };

  @override
  bool operator ==(Object other) =>
      other is TaskChanged &&
      other.taskId == taskId &&
      other.change == change &&
      other.version == version &&
      other.title == title &&
      other.done == done;

  @override
  int get hashCode => Object.hash(taskId, change, version, title, done);

  @override
  String toString() => 'TaskChanged($taskId, ${change.name}, v$version)';
}
