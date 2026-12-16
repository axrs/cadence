import 'package:cadence_contract/cadence_contract.dart';

import 'unit_of_work.dart';

/// An action that undoes a change outside the transaction of a work. `Work.onRollback` adds it.
typedef RollbackAction = Future<Checked<void>> Function();

/// The actions of each work that did not commit.
final Expando<List<RollbackAction>> _actions = Expando('cadence.work.rollback');

/// Adds the [action] to the actions of the [work].
void addRollbackAction(Work<Object?> work, RollbackAction action) => (_actions[work] ??= []).add(action);

/// Runs the actions of the [work] one time, the last action first. Gives the number of actions that failed.
///
/// An action that throws counts as a failure. This function does not throw.
Future<int> runRollbackActions(Work<Object?> work) async {
  final actions = _actions[work] ?? const <RollbackAction>[];
  _actions[work] = null;
  var failed = 0;
  for (final action in actions.reversed) {
    if (!await _ran(action)) failed++;
  }
  return failed;
}

/// Runs the [action]. Gives `true` if it passed.
Future<bool> _ran(RollbackAction action) async {
  try {
    return await action() is Pass;
  } on Object {
    return false;
  }
}
