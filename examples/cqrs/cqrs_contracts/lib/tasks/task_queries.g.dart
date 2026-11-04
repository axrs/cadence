// GENERATED CODE. Do not change this file. Run build_runner to write it again.
// A class that does not use its members mixin leaves the mixin unused.
// ignore_for_file: unused_element

part of 'task_queries.dart';

/// The contract `OutgoingTask` of [OutgoingTask].
const _$OutgoingTaskContract = Contract<OutgoingTask>(
  name: 'OutgoingTask',
  schema: ObjectRule(_$OutgoingTaskRead),
  toData: _$OutgoingTaskToData,
);

Checked<OutgoingTask> _$OutgoingTaskRead(ObjectReader f) {
  final taskId = f.required('taskId', const Described(TaskRules.id, 'The public id.'));
  final title = f.required('title', const Described(TaskRules.title, 'The title.'));
  final done = f.required('done', const Described(Flag(), 'Whether the task is done.'));
  final version = f.required(
    'version',
    const Described(TaskRules.version, 'The version of the task that the read model has.'),
  );
  return f.build(
    () => OutgoingTask(taskId: taskId.value, title: title.value, done: done.value, version: version.value),
  );
}

Object? _$OutgoingTaskToData(OutgoingTask value) => {
  'taskId': value.taskId,
  'title': value.title,
  'done': value.done,
  'version': value.version,
};

/// The members of [OutgoingTask]: `==`, `hashCode`, `toString` and `copyWith`. Mix it in to use them.
mixin _$OutgoingTaskMembers {
  /// The value as a [OutgoingTask]. Only [OutgoingTask] mixes in this mixin.
  OutgoingTask get _$value => this as OutgoingTask;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is OutgoingTask &&
          other.taskId == _$value.taskId &&
          other.title == _$value.title &&
          other.done == _$value.done &&
          other.version == _$value.version;

  @override
  int get hashCode => Object.hashAll([_$value.taskId, _$value.title, _$value.done, _$value.version]);

  @override
  String toString() =>
      'OutgoingTask(taskId: ${_$value.taskId}, title: ${_$value.title}, done: ${_$value.done}, version: ${_$value.version})';

  /// Gives a copy of the value. Each value that you give replaces the value of its field.
  OutgoingTask copyWith({
    String? taskId,
    String? title,
    bool? done,
    int? version,
  }) => OutgoingTask(
    taskId: taskId ?? _$value.taskId,
    title: title ?? _$value.title,
    done: done ?? _$value.done,
    version: version ?? _$value.version,
  );
}

/// The request contract `IncomingGetTask` of [IncomingGetTask].
const _$IncomingGetTaskContract = RequestContract<IncomingGetTask>(
  name: 'IncomingGetTask',
  read: _$IncomingGetTaskRead,
  toRequest: _$IncomingGetTaskToRequest,
);

Checked<IncomingGetTask> _$IncomingGetTaskRead(RequestReader r) {
  final taskId = r.path('taskId', const Described(TaskRules.id, 'The public id of the task.'));
  final minVersion = r.query(
    'minVersion',
    const Described(
      TaskRules.version,
      'The oldest version that the client accepts, or `null` for each version. A command gives this version.',
    ),
  );
  return r.build(() => IncomingGetTask(taskId: taskId.value, minVersion: minVersion.value));
}

/// Gives the parts of a request for [value], for a client.
ClientRequestParts _$IncomingGetTaskToRequest(IncomingGetTask value) => ClientRequestParts(
  path: {
    'taskId': RequestText.of(value.taskId)!,
  },
  query: {
    'minVersion': ?RequestText.query(value.minVersion),
  },
);

/// The members of [IncomingGetTask]: `==`, `hashCode`, `toString` and `copyWith`. Mix it in to use them.
mixin _$IncomingGetTaskMembers {
  /// The value as a [IncomingGetTask]. Only [IncomingGetTask] mixes in this mixin.
  IncomingGetTask get _$value => this as IncomingGetTask;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is IncomingGetTask && other.taskId == _$value.taskId && other.minVersion == _$value.minVersion;

  @override
  int get hashCode => Object.hashAll([_$value.taskId, _$value.minVersion]);

  @override
  String toString() => 'IncomingGetTask(taskId: ${_$value.taskId}, minVersion: ${_$value.minVersion})';

  /// Gives a copy of the value. Each value that you give replaces the value of its field.
  IncomingGetTask copyWith({
    String? taskId,
    Object? minVersion = _$keep,
  }) => IncomingGetTask(
    taskId: taskId ?? _$value.taskId,
    minVersion: identical(minVersion, _$keep) ? _$value.minVersion : minVersion as int?,
  );
}

/// The default value of a nullable parameter of `copyWith`: keep the value of the field.
const Object _$keep = Object();
