part of 'job_runner.dart';

/// What the scheduler did with a slot.
enum ScheduleAction {
  /// The scheduler enqueued the slot.
  enqueued,

  /// The run of the last slot was not finished, so the store recorded the slot as cancelled.
  skipped,

  /// The run of the last slot was not finished, so the scheduler enqueues the slot later.
  deferred,
}

/// A slot that the scheduler found, and what it did with the slot.
final class ScheduledSlot {
  /// Makes the slot.
  const ScheduledSlot(this.job, this.slot, this.action);

  /// The name of the scheduled job.
  final String job;

  /// The slot, in UTC.
  final DateTime slot;

  /// What the scheduler did.
  final ScheduleAction action;

  @override
  bool operator ==(Object other) =>
      other is ScheduledSlot && other.job == job && other.slot == slot && other.action == action;

  @override
  int get hashCode => Object.hash(job, slot, action);

  @override
  String toString() => 'ScheduledSlot($job, ${slot.toIso8601String()}, ${action.name})';
}

/// The results of one [JobRunner.schedule].
final class ScheduleReport {
  /// Makes the report.
  ScheduleReport(List<ScheduledSlot> slots) : slots = List.unmodifiable(slots);

  /// Each slot that the scheduler found, in the sequence of the jobs, the oldest slot first.
  final List<ScheduledSlot> slots;

  /// The slots that the scheduler enqueued.
  List<ScheduledSlot> get enqueued => [
    for (final slot in slots)
      if (slot.action == .enqueued) slot,
  ];

  @override
  String toString() => 'ScheduleReport(${slots.length} slots)';
}

/// One pass of the scheduler over the due slots of one scheduled job.
///
/// The overlap rule of the job also applies between the slots of one pass, for example after a catch-up.
final class _SlotPass<D> {
  _SlotPass(this.store, this.job, {required this.now, required ScheduledRun? last}) {
    // The latest slot can be a cancelled skip, so the store also gives the oldest run that is not finished.
    if (last != null && last.busy) _open.add(last.openSlot ?? last.slot);
  }

  final JobStore store;
  final ScheduledJob<D> job;
  final DateTime now;

  /// The slots of the pass, with their actions.
  final List<ScheduledSlot> slots = [];

  /// Has the slot of the run that is not finished, for the note of a skipped slot. It is empty if no run is open.
  final List<DateTime> _open = [];

  /// Enqueues each of the [due] slots, the oldest first. Gives the slots with their actions.
  ///
  /// If the store cannot enqueue a slot, stops and gives that `Fail`.
  Future<Checked<List<ScheduledSlot>>> run(Iterable<DateTime> due) async {
    for (final slot in due) {
      final action = _actionFor();
      slots.add(ScheduledSlot(job.name, slot, action));
      if (action == .deferred) continue;
      if (action == .enqueued && job.overlap != .allow) {
        _open
          ..clear()
          ..add(slot);
      }
      if (await _enqueue(slot, action) case Fail(:final issues)) return Fail(issues);
    }
    return Pass(slots);
  }

  /// Gives the action for the next slot, from the overlap rule of the job.
  ScheduleAction _actionFor() => switch (job.overlap) {
    .skip when _open.isNotEmpty => .skipped,
    .queue when _open.isNotEmpty => .deferred,
    .skip || .queue || .allow => .enqueued,
  };

  /// Enqueues the [slot] with the id `ScheduledJob.slotId`. A skipped slot is then cancelled.
  Future<Checked<void>> _enqueue(DateTime slot, ScheduleAction action) async {
    final queued = QueuedJob(
      jobId: JobId(job.slotId(slot)),
      name: job.name,
      input: ScheduledJob.slotData(slot),
      enqueuedAt: now,
      dueAt: slot,
      queue: job.queue.name,
      scheduledFor: slot,
    );
    if (await store.enqueue(queued) case Fail(:final issues)) return Fail(issues);
    return action == .skipped ? _cancel(queued, slot) : Checked.ok;
  }

  /// Cancels the skipped [queued] job, only while no worker claimed it.
  ///
  /// Another scheduler can enqueue the same slot after the run before it finished, and a worker can then run it.
  /// Then the slot is enqueued.
  Future<Checked<void>> _cancel(QueuedJob queued, DateTime slot) async {
    final note = 'skipped: the run for ${_open.map((open) => open.toIso8601String()).join()} is not finished';
    switch (await store.finish(queued.jobId, state: .cancelled, note: note, attempt: 0)) {
      case Pass():
        return Checked.ok;
      case Fail(:final issues) when issues.any((issue) => issue.kind is Conflict):
        slots.setAll(slots.length - 1, [ScheduledSlot(job.name, slot, .enqueued)]);
        return Checked.ok;
      case Fail(:final issues):
        return Fail(issues);
    }
  }
}

/// Enqueues the due slots of one scheduled [job]. Gives the slots with their actions.
Future<Checked<List<ScheduledSlot>>> _scheduleJob<D>(
  JobStore store,
  ScheduledJob<D> job,
  ({DateTime now, DateTime recent}) times,
) async => switch (await store.lastScheduled(job.name)) {
  Fail(:final issues) => Fail(issues),
  Pass(value: final last) => await _SlotPass(store, job, now: times.now, last: last).run(_dueSlots(job, last, times)),
};

/// Gives the slots of the [job] after its [last] slot, to now, with the catch-up rule of the job. The oldest slot
/// is first. If the store has no slot, the job starts at the grace time.
Iterable<DateTime> _dueSlots<D>(
  ScheduledJob<D> job,
  ScheduledRun? last,
  ({DateTime now, DateTime recent}) times,
) {
  final (:now, :recent) = times;
  final since = last?.slot ?? recent;
  return switch (job.catchUp) {
    // The grace time limits the slots of `none`.
    .none => job.schedule.slots(since.isAfter(recent) ? since : recent, now, limit: job.maxCatchUp),
    .latestOnly => job.schedule.slots(since, now, limit: 1),
    .all => job.schedule.slots(since, now, limit: job.maxCatchUp),
  }.reversed;
}
