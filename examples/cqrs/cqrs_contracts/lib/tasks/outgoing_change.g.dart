// GENERATED CODE. Do not change this file. Run build_runner to write it again.
// A class that does not use its members mixin leaves the mixin unused.
// ignore_for_file: unused_element

part of 'outgoing_change.dart';

/// The contract `OutgoingChange` of [OutgoingChange].
const _$OutgoingChangeContract = Contract<OutgoingChange>(
  name: 'OutgoingChange',
  schema: ObjectRule(_$OutgoingChangeRead),
  toData: _$OutgoingChangeToData,
);

Checked<OutgoingChange> _$OutgoingChangeRead(ObjectReader f) {
  final taskId = f.required('taskId', const Described(TaskRules.id, 'The public id of the task.'));
  final version = f.required(
    'version',
    const Described(
      TaskRules.version,
      'The version of the task after the change. The event of the change has the same version.',
    ),
  );
  return f.build(() => OutgoingChange(taskId: taskId.value, version: version.value));
}

Object? _$OutgoingChangeToData(OutgoingChange value) => {
  'taskId': value.taskId,
  'version': value.version,
};

/// The members of [OutgoingChange]: `==`, `hashCode`, `toString` and `copyWith`. Mix it in to use them.
mixin _$OutgoingChangeMembers {
  /// The value as a [OutgoingChange]. Only [OutgoingChange] mixes in this mixin.
  OutgoingChange get _$value => this as OutgoingChange;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is OutgoingChange && other.taskId == _$value.taskId && other.version == _$value.version;

  @override
  int get hashCode => Object.hashAll([_$value.taskId, _$value.version]);

  @override
  String toString() => 'OutgoingChange(taskId: ${_$value.taskId}, version: ${_$value.version})';

  /// Gives a copy of the value. Each value that you give replaces the value of its field.
  OutgoingChange copyWith({
    String? taskId,
    int? version,
  }) => OutgoingChange(
    taskId: taskId ?? _$value.taskId,
    version: version ?? _$value.version,
  );
}
