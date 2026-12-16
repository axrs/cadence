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
/// [decode]. The input of the job is Data. The JSON codec of cadence writes it, so a timestamp, bytes and a decimal
/// become text, as in a JSON response.
abstract final class SqsJobMessage {
  /// Gives the JSON text of the [job].
  ///
  /// If the JSON codec cannot write a value of the input, for example an infinite number, gives the `Fail` of the
  /// codec. This method does not throw.
  static Checked<String> encode(QueuedJob job) => StoredData.toText({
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
  static Checked<QueuedJob> decode(String body) => _objectOf(body).andThen(_queuedJob);

  /// Gives the JSON object of the [body], or a `Fail` with `Malformed`.
  static Checked<Map<String, Object?>> _objectOf(String body) {
    final Object? data;
    try {
      data = jsonDecode(body);
    } on FormatException catch (error) {
      return Fail(Issues.single(const Malformed('json'), hint: Because('The message is not JSON (${error.message}).')));
    }
    if (data is! Map<String, Object?>) return malformedEvent('The message is not a JSON object.');
    return Pass(data);
  }

  /// The hint of a message with no field of the job.
  static const _noFields = 'The message has no jobId, name, enqueuedAt or dueAt.';

  /// Gives the queued job of the JSON object [data] of a message.
  static Checked<QueuedJob> _queuedJob(Map<String, Object?> data) {
    final jobId = textAt('jobId', data);
    final name = textAt('name', data);
    final enqueuedAt = DateTime.tryParse(textAt('enqueuedAt', data) ?? '');
    final dueAt = DateTime.tryParse(textAt('dueAt', data) ?? '');
    if (jobId == null || name == null || enqueuedAt == null || dueAt == null) return malformedEvent(_noFields);
    return Pass(
      QueuedJob(
        jobId: JobId(jobId),
        name: name,
        input: data['input'],
        enqueuedAt: enqueuedAt.toUtc(),
        dueAt: dueAt.toUtc(),
        queue: textAt('queue', data) ?? 'standard',
        dedupeKey: textAt('dedupeKey', data),
        requestId: _requestIdOf(textAt('requestId', data)),
        traceId: textAt('traceId', data),
        traceparent: textAt('traceparent', data),
        scheduledFor: _timeOf(textAt('scheduledFor', data)),
      ),
    );
  }

  /// Gives the UTC time of the [text], or `null` if there is no text or the text is not a time.
  static DateTime? _timeOf(String? text) => text == null ? null : DateTime.tryParse(text)?.toUtc();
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
    final handled = await _handled(
      runner,
      record,
      messageId: messageId,
      deadline: deadline,
      deadLetter: deadLetter,
    );
    if (!handled) failed.add(messageId);
  }
  return {
    'batchItemFailures': [
      for (final id in failed) {'itemIdentifier': id},
    ],
  };
}

/// Runs the job of one SQS [record] with the [runner]. Gives `false` if SQS must deliver the message again.
///
/// A record after the [deadline], or a message that does not decode, is not handled. A dead job is handled only if
/// the [deadLetter] keeps it.
Future<bool> _handled<R, D>(
  JobRunner<R, D> runner,
  Map<String, Object?> record, {
  required String messageId,
  required DateTime? deadline,
  required DeadLetter? deadLetter,
}) async {
  if (deadline != null && !DateTime.now().toUtc().isBefore(deadline.subtract(LambdaRuntime.afterResponseMargin))) {
    return false;
  }
  final decoded = SqsJobMessage.decode(textAt('body', record) ?? '');
  if (decoded case Fail(:final issues)) {
    _logUnreadable(runner.logger, messageId, issues);
    return false;
  }
  final job = decoded.valueOrNull!;
  final count = int.tryParse(textAt('ApproximateReceiveCount', objectAt('attributes', record)) ?? '') ?? 1;
  final attempt = await runner.attempt(job, attempt: count < 1 ? 1 : count);
  final decision = runner.decide(attempt);
  return switch (decision.next) {
    .done || .cancelled => true,
    .requeued || .retried => false,
    .dead => await _keptDead(deadLetter, attempt, job: job, issues: decision.issues!, logger: runner.logger),
  };
}

/// Writes the dead [attempt] to the [logger], and gives `true` if the [deadLetter] keeps the [job].
Future<bool> _keptDead(
  DeadLetter? deadLetter,
  JobAttempt attempt, {
  required QueuedJob job,
  required Issues issues,
  required Logger logger,
}) async {
  _logDead(logger, attempt, issues);
  final kept = deadLetter == null ? null : await _keep(deadLetter, job, issues);
  return kept is Pass<void>;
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
      Pass(value: final app) when !app.hasJobs => Fail(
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

/// Gives the request id of the stored [value], or `null` if the value is not a text.
RequestId? _requestIdOf(Object? value) => value is String ? RequestId(value) : null;
