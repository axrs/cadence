/// The body of the response to a command.
///
/// The body gives the version of the change. A client can send this version as `minVersion` of `GetTask`, and
/// then see its own change.
library;

import 'package:cadence_contract/cadence_contract.dart';

import 'task_rules.dart';

part 'outgoing_change.g.dart';

/// The change that a command accepted: the task and its new version.
///
/// The read model shows the change after the projector applies the event. A client that must read its own change
/// waits until a query gives this [version] or a newer version.
@OutgoingContract(name: 'OutgoingChange')
final class OutgoingChange {
  /// Makes the body.
  const OutgoingChange({required this.taskId, required this.version});

  /// The public id of the task.
  @Rule(TaskRules.id)
  final String taskId;

  /// The version of the task after the change. The event of the change has the same version.
  @Rule(TaskRules.version)
  final int version;

  /// The contract of the body.
  static const contract = _$OutgoingChangeContract;

  @override
  bool operator ==(Object other) => other is OutgoingChange && other.taskId == taskId && other.version == version;

  @override
  int get hashCode => Object.hash(taskId, version);

  @override
  String toString() => 'OutgoingChange($taskId, $version)';
}

/// The responses of each command: `202` with the change, and the URI of the task in `Location`.
const changeAccepted = {
  202: ResponseSpec.of(OutgoingChange.contract, headers: {'location'}),
};
