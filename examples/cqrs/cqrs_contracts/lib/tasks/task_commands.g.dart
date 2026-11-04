// GENERATED CODE. Do not change this file. Run build_runner to write it again.
// A class that does not use its members mixin leaves the mixin unused.
// ignore_for_file: unused_element

part of 'task_commands.dart';

/// The request contract `IncomingDeleteTask` of [IncomingDeleteTask].
const _$IncomingDeleteTaskContract = RequestContract<IncomingDeleteTask>(
  name: 'IncomingDeleteTask',
  read: _$IncomingDeleteTaskRead,
  toRequest: _$IncomingDeleteTaskToRequest,
);

Checked<IncomingDeleteTask> _$IncomingDeleteTaskRead(RequestReader r) {
  final taskId = r.path('taskId', const Described(TaskRules.id, 'The public id of the task.'));
  return r.build(() => IncomingDeleteTask(taskId: taskId.value));
}

/// Gives the parts of a request for [value], for a client.
ClientRequestParts _$IncomingDeleteTaskToRequest(IncomingDeleteTask value) => ClientRequestParts(
  path: {
    'taskId': RequestText.of(value.taskId)!,
  },
);

/// The members of [IncomingDeleteTask]: `==`, `hashCode`, `toString` and `copyWith`. Mix it in to use them.
mixin _$IncomingDeleteTaskMembers {
  /// The value as a [IncomingDeleteTask]. Only [IncomingDeleteTask] mixes in this mixin.
  IncomingDeleteTask get _$value => this as IncomingDeleteTask;

  @override
  bool operator ==(Object other) =>
      identical(this, other) || other is IncomingDeleteTask && other.taskId == _$value.taskId;

  @override
  int get hashCode => Object.hashAll([_$value.taskId]);

  @override
  String toString() => 'IncomingDeleteTask(taskId: ${_$value.taskId})';

  /// Gives a copy of the value. Each value that you give replaces the value of its field.
  IncomingDeleteTask copyWith({
    String? taskId,
  }) => IncomingDeleteTask(
    taskId: taskId ?? _$value.taskId,
  );
}
