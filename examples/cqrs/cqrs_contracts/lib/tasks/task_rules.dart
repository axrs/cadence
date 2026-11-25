/// The rules of the fields of a task.
///
/// The commands, the queries and the event use the same rules. Thus a field has the same limits in each place.
library;

import 'package:cadence_contract/cadence_contract.dart';

/// The rules of the fields of a task, for the commands, the events and the queries.
abstract final class TaskRules {
  /// The public id of a task, for example `tsk_1`.
  static const id = TextRule(maxLength: 22, pattern: r'^tsk_[0-9]{1,18}$', patternName: 'task_id', examples: ['tsk_1']);

  /// The title of a task. The rule removes the spaces at the start and at the end.
  static const title = TextRule(trim: true, minLength: 1, maxLength: 200);

  /// The version of a task. The first version is 1, and each change adds 1.
  static const version = Integer(min: 1);
}
