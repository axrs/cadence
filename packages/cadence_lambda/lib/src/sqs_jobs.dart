/// The background jobs of an app on Lambda, from SQS batches.
library;

import 'dart:convert';

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';

import 'event_format.dart';
import 'invocation.dart';
import 'lambda_runtime.dart';
import 'scheduler_jobs.dart';

/// Keeps a job that cannot run again, for example in a dead-letter queue or a table.
///
/// If the result is `Pass`, the runtime deletes the message from the queue. If the result is `Fail`, the runtime
/// reports the message as failed, so SQS delivers it again.
typedef DeadLetter = Future<Checked<void>> Function(QueuedJob job, Issues issues);

/// The body of an SQS message that carries one job: the JSON of a [QueuedJob].
///
/// A producer, for example a job store that sends to SQS, writes the body with [encode]. `serveJobs` reads it with
/// [decode]. The input of the job is Data, so JSON can carry it.
abstract final class SqsJobMessage {
  /// Gives the JSON text of the [job].
  static String encode(QueuedJob job) => jsonEncode({
    'jobId': job.jobId,
    'name': job.name,
    'input': job.input,
    'enqueuedAt': job.enqueuedAt.toUtc().toIso8601String(),
    'dueAt': job.dueAt.toUtc().toIso8601String(),
    'queue': job.queue,
    'dedupeKey': ?job.dedupeKey,
    'requestId': ?job.requestId,
    'traceId': ?job.traceId,
    'traceparent': ?job.traceparent,
    'scheduledFor': ?job.scheduledFor?.toUtc().toIso8601String(),
  });

  /// Reads the job from the JSON text [body].
  ///
  /// If the body is not JSON, or if it has no `jobId`, `name`, `enqueuedAt` or `dueAt`, gives a `Fail`.
  static Checked<QueuedJob> decode(String body) {
    final Object? data;
    try {
      data = jsonDecode(body);
    } on FormatException catch (error) {
      return Fail(Issues.single(const Malformed('json'), hint: Because('The message is not JSON (${error.message}).')));
    }
    if (data is! Map<String, Object?>) {
      return Fail(Issues.single(const Malformed('event'), hint: const Because('The message is not a JSON object.')));
    }
    final jobId = textAt('jobId', data);
    final name = textAt('name', data);
    final enqueuedAt = DateTime.tryParse(textAt('enqueuedAt', data) ?? '');
    final dueAt = DateTime.tryParse(textAt('dueAt', data) ?? '');
    if (jobId == null || name == null || enqueuedAt == null || dueAt == null) {
      return Fail(
        Issues.single(
          const Malformed('event'),
          hint: const Because('The message has no jobId, name, enqueuedAt or dueAt.'),
        ),
      );
    }
    final slot = textAt('scheduledFor', data);
    return Pass(
      QueuedJob(
        jobId: jobId,
        name: name,
        input: data['input'],
        enqueuedAt: enqueuedAt.toUtc(),
        dueAt: dueAt.toUtc(),
        queue: textAt('queue', data) ?? 'standard',
        dedupeKey: textAt('dedupeKey', data),
        requestId: textAt('requestId', data),
        traceId: textAt('traceId', data),
        traceparent: textAt('traceparent', data),
        scheduledFor: slot == null ? null : DateTime.tryParse(slot)?.toUtc(),
      ),
    );
  }
}

/// Whether the [event] is an SQS batch: a list of `Records` from the source `aws:sqs`.
bool isSqsBatch(Map<String, Object?> event) => switch (event['Records']) {
  final List<Object?> records =>
    records.isNotEmpty && records.every((record) => record is Map && record['eventSource'] == 'aws:sqs'),
  _ => false,
};

/// Runs each job of the SQS batch [event] with [runner], and gives the response with the failed messages.
///
/// Each message is one attempt of one job. `ApproximateReceiveCount` is the number of the attempt, so the retry
/// policy of the job applies. The response has the form of partial batch failure reporting:
/// `{"batchItemFailures": [{"itemIdentifier": "<messageId>"}]}`. Enable `ReportBatchItemFailures` on the event
/// source mapping.
///
/// | Attempt | Message |
/// |---|---|
/// | `done` or `cancelled` | deleted |
/// | `retryLater`, or a `Fail` that the policy retries | failed: SQS delivers it again after the visibility timeout |
/// | dead, and [deadLetter] keeps it | deleted |
/// | dead, with no [deadLetter] or a `Fail` of it | failed: the redrive policy of the queue moves it to the dead-letter queue |
/// | a body that does not decode | failed |
///
/// The runner runs the jobs one at a time. If the margin before the [deadline] starts, the runtime does not start
/// the next job, and reports the remaining messages as failed. This method does not throw.
Future<Map<String, Object?>> answerSqsBatch<R, D>(
  JobRunner<R, D> runner,
  Map<String, Object?> event, {
  DateTime? deadline,
  DeadLetter? deadLetter,
}) async {
  final failed = <String>[];
  final records = [...(event['Records']! as List<Object?>).whereType<Map<String, Object?>>()];
  for (final record in records) {
    final messageId = textAt('messageId', record) ?? '';
    if (deadline != null && !DateTime.now().toUtc().isBefore(deadline.subtract(LambdaRuntime.afterResponseMargin))) {
      failed.add(messageId);
      continue;
    }
    final QueuedJob job;
    switch (SqsJobMessage.decode(textAt('body', record) ?? '')) {
      case Pass(:final value):
        job = value;
      case Fail(:final issues):
        _logUnreadable(runner.logger, messageId, issues);
        failed.add(messageId);
        continue;
    }
    final count = int.tryParse(textAt('ApproximateReceiveCount', objectAt('attributes', record)) ?? '') ?? 1;
    final attempt = await runner.attempt(job, attempt: count < 1 ? 1 : count);
    final decision = runner.decide(attempt);
    switch (decision.next) {
      case .done || .cancelled:
        break;
      case .requeued || .retried:
        failed.add(messageId);
      case .dead:
        final issues = decision.issues!;
        _logDead(runner.logger, attempt, issues);
        final kept = deadLetter == null ? null : await _keep(deadLetter, job, issues);
        if (kept is! Pass<void>) failed.add(messageId);
    }
  }
  return {
    'batchItemFailures': [
      for (final id in failed) {'itemIdentifier': id},
    ],
  };
}

Future<Checked<void>> _keep(DeadLetter deadLetter, QueuedJob job, Issues issues) async {
  try {
    return await deadLetter(job, issues);
  } on Object catch (error, stackTrace) {
    return Fail(Issues.single(Unexpected(error, stackTrace)));
  }
}

/// Answers one [invocation] of `serveJobs` with the [runner].
///
/// - An SQS batch: see [answerSqsBatch].
/// - The event of a slot of EventBridge Scheduler ([SchedulerEvent]): see [answerSchedulerEvent].
///
/// If the event is not one of these, gives a `Fail`. The runtime then sends the issues to `/invocation/{id}/error`.
Future<Checked<LambdaReply>> answerJobs<R, D>(
  JobRunner<R, D> runner,
  Invocation invocation, {
  DeadLetter? deadLetter,
}) async {
  final event = invocation.event;
  if (event != null && SchedulerEvent.recognises(event)) {
    return switch (await answerSchedulerEvent(runner, event, deadLetter: deadLetter)) {
      Pass(:final value) => Pass(LambdaReply(value)),
      Fail(:final issues) => Fail(issues),
    };
  }
  if (event == null || !isSqsBatch(event)) {
    return Fail(
      Issues.single(
        const Malformed('event'),
        hint: const Because('The event is not an SQS batch of jobs or a scheduler event.'),
      ),
    );
  }
  return Pass(
    LambdaReply(await answerSqsBatch(runner, event, deadline: invocation.deadline, deadLetter: deadLetter)),
  );
}

/// Serves the background jobs of the app that `init` makes, from SQS batches and EventBridge Scheduler.
extension ServeJobs on LambdaRuntime {
  /// Runs the jobs of each SQS batch and each scheduler event with a `JobRunner` of the app. See [answerJobs].
  ///
  /// The runtime calls [init] one time. If the app has no jobs, the runtime reports a `Fail` to `/init/error`.
  /// [deadLetter] keeps a dead job. See [serveInvocations] for the loop. This method does not throw.
  Future<Checked<void>> serveJobs<R, D>({
    required LambdaInit<App<R, D>> init,
    DeadLetter? deadLetter,
    Clock clock = const Clock.system(),
  }) => serveInvocations<JobRunner<R, D>>(
    init: () async => switch (await init()) {
      Pass(value: final app) when app.jobRegistry.jobs.isEmpty => Fail(
        Issues.single(
          const Required(),
          at: const IssuePath.from(.internal) / 'settings' / 'jobs',
          hint: const Because('jobs: serveJobs needs an app with jobs.'),
        ),
      ),
      Pass(value: final app) => Pass(JobRunner.of(app, clock: clock)),
      Fail(:final issues) => Fail(issues),
    },
    handle: (runner, invocation) => answerJobs(runner, invocation, deadLetter: deadLetter),
  );
}

/// Writes an error for the SQS message [messageId] that is not a job, with the [issues].
void _logUnreadable(Logger logger, String messageId, Issues issues) => logger.error(
  'An SQS message is not a job. SQS delivers it again.',
  fields: {
    'messageId': messageId,
    'issues': [for (final issue in issues) issue.code],
  },
);

/// Writes an error for the job of the [attempt] that is dead with the [issues].
void _logDead(Logger logger, JobAttempt attempt, Issues issues) => logger.error(
  'A job is dead.',
  fields: {
    'jobId': attempt.job.jobId,
    'job': attempt.job.name,
    'attempt': attempt.attempt,
    'issues': [for (final issue in issues) issue.code],
  },
);
