/// The scheduled jobs of an app on Lambda, from EventBridge Scheduler.
library;

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';

import 'event_format.dart';
import 'sqs_jobs.dart';

/// The event that an EventBridge Scheduler schedule sends for one slot of a scheduled job.
///
/// Each scheduled job has one schedule. The input of its target is this JSON, with the context attribute of the
/// scheduler for the time of the slot:
///
/// ```json
/// {"source": "cadence.scheduler", "job": "NightlyCleanup", "scheduledFor": "<aws.scheduler.scheduled-time>"}
/// ```
abstract final class SchedulerEvent {
  /// The value of `source` in the event.
  static const source = 'cadence.scheduler';

  /// The context attribute of EventBridge Scheduler that gives the time of the slot.
  static const scheduledTime = '<aws.scheduler.scheduled-time>';

  /// Gives the input of the target of the schedule of the job [name]. The scheduler puts the time in place of
  /// [scheduledTime].
  static Map<String, Object?> input(String name) => {'source': source, 'job': name, 'scheduledFor': scheduledTime};

  /// Whether the [event] is the event of a slot.
  static bool recognises(Map<String, Object?> event) => event['source'] == source;

  /// Gives the queued job of the slot of the [event], with the [jobs] of the app.
  ///
  /// The job id is the slot id, `<name>@<slot>`, so the job id is the same in each retry of the slot. If the job is
  /// not a scheduled job of the app, or if the time is not correct, gives a `Fail`.
  static Checked<QueuedJob> decode<D>(Map<String, Object?> event, JobRegistry<D> jobs, {DateTime? now}) {
    final name = textAt(event, 'job');
    final slot = DateTime.tryParse(textAt(event, 'scheduledFor') ?? '')?.toUtc();
    if (name == null || slot == null) {
      return Fail(
        Issues.single(
          const Malformed('event'),
          hint: const Because('The scheduler event has no job, or no scheduledFor time.'),
        ),
      );
    }
    final scheduled = [...jobs.jobs.whereType<ScheduledJob<D>>()];
    final job = scheduled.where((job) => job.name == name).firstOrNull;
    if (job == null) {
      return Fail(
        Issues.of(
          Issue(
            NotOneOf([for (final job in scheduled) job.name]),
            at: IssuePath.root / 'job',
            received: Recorded(name),
          ),
        ),
      );
    }
    return Pass(
      QueuedJob(
        jobId: job.slotId(slot),
        name: job.name,
        input: ScheduledJob.slotData(slot),
        enqueuedAt: (now ?? DateTime.now()).toUtc(),
        dueAt: slot,
        queue: job.queue.name,
        scheduledFor: slot,
      ),
    );
  }
}

/// Runs the slot of the scheduler [event] with [runner], and gives the response or a `Fail`.
///
/// The scheduler invokes the function asynchronously. Thus a `Fail` goes to `/invocation/{id}/error`, and Lambda and
/// the retry policy of the schedule run the slot again with the same job id.
///
/// | Attempt | Result |
/// |---|---|
/// | `done` or `cancelled` | `Pass` with the job id and the outcome |
/// | `retryLater`, or a `Fail` that the policy retries | `Fail`: the slot runs again |
/// | dead, and [deadLetter] keeps it | `Pass` with the outcome `dead` |
/// | dead, with no [deadLetter] or a `Fail` of it | `Fail`: the dead-letter queue of the schedule gets the event at the end |
///
/// Each invocation is attempt 1, because the event does not give a count. The overlap and catch-up rules of the job
/// do not apply: the scheduler sends each slot. This method does not throw.
Future<Checked<Map<String, Object?>>> answerSchedulerEvent<R, D>(
  JobRunner<R, D> runner,
  Map<String, Object?> event, {
  DeadLetter? deadLetter,
}) async {
  final QueuedJob job;
  switch (SchedulerEvent.decode(event, runner.jobs, now: runner.clock.now())) {
    case Pass(:final value):
      job = value;
    case Fail(:final issues):
      return Fail(issues);
  }
  final attempt = await runner.attempt(job);
  final decision = runner.decide(attempt);
  Map<String, Object?> report(String outcome) => {'jobId': job.jobId, 'outcome': outcome};
  switch (decision.next) {
    case .done:
      return Pass(report('done'));
    case .cancelled:
      return Pass(report('cancelled'));
    case .requeued:
      return Fail(
        Issues.single(
          const Unavailable(),
          hint: Because(
            decision.note == null ? 'The job asked to run later.' : 'The job asked to run later (${decision.note}).',
          ),
        ),
      );
    case .retried:
      return Fail(decision.issues!);
    case .dead:
      final issues = decision.issues!;
      _logDead(runner.logger, job, issues);
      if (deadLetter == null) return Fail(issues);
      try {
        return switch (await deadLetter(job, issues)) {
          Pass() => Pass(report('dead')),
          Fail(issues: final more) => Fail(issues + more),
        };
      } on Object catch (error, stackTrace) {
        return Fail(issues + Issues.single(Unexpected(error, stackTrace)));
      }
  }
}

/// Writes an error for the scheduled [job] that is dead with the [issues].
void _logDead(Logger logger, QueuedJob job, Issues issues) => logger.error(
  'A scheduled job is dead.',
  fields: {
    'jobId': job.jobId,
    'job': job.name,
    'issues': [for (final issue in issues) issue.code],
  },
);
