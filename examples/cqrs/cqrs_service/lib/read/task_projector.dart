/// The projector: the only code that writes the read model.
///
/// `todoEffects` in `build_todo_app.dart` sends each `TaskChanged` to [TaskProjector.apply]. The engine calls it
/// after the response, and the relay calls it again if a delivery fails.
library;

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cqrs_contracts/cqrs_contracts.dart';

import 'task_views.dart';

/// Applies each `TaskChanged` event to the read model.
///
/// The outbox delivers an event at least one time, so the projector must be safe to repeat. It does these checks:
///
/// 1. If the projector applied the effect id of the event before, it does nothing.
/// 2. If the view has the version of the event or a newer version, it records the effect id and changes nothing.
/// 3. Else it puts the view of the new version, and records the effect id.
///
/// The engine runs the projector in a unit of work, and records the delivery in the same unit of work. Thus a
/// failed delivery does not change the read model. The projector writes the line `projection.updated` or
/// `projection.skipped` to the log. It does not throw.
final class TaskProjector {
  /// Makes the projector with the store of the read model.
  const TaskProjector(this._views);

  /// The read model, in the unit of work of the delivery.
  final TaskViewStore _views;

  /// Applies the [event] that the engine delivers with the context [ctx].
  Future<Checked<void>> apply(TaskChanged event, EffectContext ctx) async {
    final fields = {'taskId': event.taskId, 'change': event.change.name, 'taskVersion': event.version};
    switch (await _views.wasProjected(ctx.effectId)) {
      case Fail(:final issues):
        return Fail(issues);
      case Pass(value: true):
        ctx.logger.info('projection.skipped', fields: {...fields, 'reason': 'replayed'});
        return Checked.ok;
      case Pass(value: false):
    }
    final TaskView? current;
    switch (await _views.find(event.taskId)) {
      case Fail(:final issues):
        return Fail(issues);
      case Pass(:final value):
        current = value;
    }
    if (current != null && current.version >= event.version) {
      ctx.logger.info('projection.skipped', fields: {...fields, 'reason': 'old_version'});
      return _views.skip(ctx.effectId);
    }
    final view = TaskView(
      id: event.taskId,
      title: event.title ?? current?.title ?? '',
      done: event.done ?? current?.done ?? false,
      version: event.version,
      deleted: event.change == .deleted,
    );
    ctx.logger.info('projection.updated', fields: fields);
    return _views.put(view, effectId: ctx.effectId);
  }
}
