/// Background jobs: the definition of a job, its handler, its outcome and the registry of the jobs of an app.
library;

import 'package:cadence_contract/cadence_contract.dart';

import '../effect/effects.dart';
import '../support/clock.dart';
import '../support/retry_policy.dart';
import '../telemetry/logger.dart';
import '../trace/outbound_context.dart';
import '../trace/span_context.dart';
import '../work/work_options.dart';
import 'job_id.dart';
import 'schedule.dart';

export 'schedule.dart';

/// The outcome of one attempt of a job that did not fail, as the handler gives it.
///
/// A failure is a `Fail` from `JobHandler.run`, not an outcome. The runner changes the outcome into a `JobDecision`.
/// A `JobResult` keeps the attempt and the decision for one claimed job. A `JobReport` keeps the `JobResult` of each
/// job of one run of the runner.
sealed class JobOutcome {
  const JobOutcome();

  /// The job is complete. The unit of work commits, and the recorded effects go out.
  ///
  /// If the job runs a long-running operation, the operation succeeds, and [location] is the URI of its result.
  const factory JobOutcome.done({String? note, Uri? location}) = JobDone;

  /// The job must run again after [after]. The unit of work commits, so the progress stays.
  ///
  /// This outcome is not a failure. It does not use an attempt.
  const factory JobOutcome.retryLater({required Duration after, String? reason}) = JobRetryLater;

  /// The job must stop. The unit of work commits. The job does not run again, and it is not a dead letter.
  const factory JobOutcome.cancelled({required String reason}) = JobCancelled;

  /// The text of the outcome, for a log. Each subclass gives it.
  @override
  // The declaration tells DCM that each subclass gives a text. It is not a new implementation.
  // ignore: avoid-unnecessary-overrides
  String toString();
}

/// The job is complete.
final class JobDone extends JobOutcome {
  /// Makes the outcome, with an optional [note] for the trace.
  const JobDone({this.note, this.location});

  /// A note for the trace, for example `file deleted`, or `null`.
  final String? note;

  /// The URI of the result of a long-running operation, or `null`.
  final Uri? location;

  @override
  bool operator ==(Object other) => other is JobDone && other.note == note && other.location == location;

  @override
  int get hashCode => Object.hash(JobDone, note, location);

  @override
  String toString() => note == null ? 'JobOutcome.done' : 'JobOutcome.done($note)';
}

/// The job must run again after [after].
final class JobRetryLater extends JobOutcome {
  /// Makes the outcome with the wait [after] and an optional [reason].
  const JobRetryLater({required this.after, this.reason});

  /// The time to wait before the next run.
  final Duration after;

  /// Why the job must run again, or `null`.
  final String? reason;

  @override
  bool operator ==(Object other) => other is JobRetryLater && other.after == after && other.reason == reason;

  @override
  int get hashCode => Object.hash(JobRetryLater, after, reason);

  @override
  String toString() => 'JobOutcome.retryLater($after${reason == null ? '' : ', $reason'})';
}

/// The job must stop, with no retry.
final class JobCancelled extends JobOutcome {
  /// Makes the outcome with the [reason].
  const JobCancelled({required this.reason});

  /// Why the job stopped.
  final String reason;

  @override
  bool operator ==(Object other) => other is JobCancelled && other.reason == reason;

  @override
  int get hashCode => Object.hash(JobCancelled, reason);

  @override
  String toString() => 'JobOutcome.cancelled($reason)';
}

/// The facts that a job handler gets about one attempt.
final class JobContext {
  /// Makes the context of one attempt.
  ///
  /// The runner of the jobs makes it. A test can make it with `JobProbe`.
  JobContext({
    required this.jobId,
    required this.name,
    required this.attempt,
    required this.enqueuedAt,
    required this.deadline,
    required this.effects,
    this.clock = const Clock.system(),
    this.scheduledFor,
    SpanContext? trace,
    void Function(String key, Object? value)? onNote,
    Future<void> Function(double fraction, String? message)? onProgress,
    bool Function()? isCancelled,
    Logger? logger,
  }) : trace = trace ?? SpanContext.of(null),
       _onNote = onNote,
       _onProgress = onProgress,
       _isCancelled = isCancelled,
       logger = (logger ?? Logger.none()).child({'job': name, 'jobId': jobId, 'attempt': attempt});

  /// The id of the job. It does not change across attempts. Use it as the idempotency key of calls to other
  /// systems.
  ///
  /// The id is the id of the effect that enqueued the job, or the id of the slot of a scheduled job.
  final JobId jobId;

  /// The name of the job.
  final String name;

  /// The number of the attempt. The first attempt is 1.
  final int attempt;

  /// The time when the job went into the queue.
  final DateTime enqueuedAt;

  /// The slot of a scheduled job, or `null`. It is the time that the run is for, not the current time.
  final DateTime? scheduledFor;

  /// The time when the attempt stops, from the timeout of the job.
  final DateTime deadline;

  /// The effects of this attempt. A job can record effects, and it can enqueue other jobs.
  final Effects effects;

  /// The source of the current time.
  final Clock clock;

  /// The span of this attempt. It is in a new trace, with a link to the span that put the job in the queue.
  ///
  /// If you make a context with no span, the context makes a new span. To send the trace to another system, use
  /// [outboundHeaders].
  final SpanContext trace;

  /// The logger of this attempt.
  ///
  /// Each record has the fields of the logger that the runner gave. These are the `requestId` and the `traceId` of
  /// the request that enqueued the job, if there is one. Each record also has `job` (the [name]), `jobId` and `attempt`. If the
  /// context has no logger, the logger drops each record.
  final Logger logger;

  final void Function(String key, Object? value)? _onNote;
  final Future<void> Function(double fraction, String? message)? _onProgress;
  final bool Function()? _isCancelled;

  /// Gives the headers that send the trace of this attempt to another system, for each HTTP client.
  ///
  /// The headers are `traceparent` with a new child span of [trace], and `tracestate` if the trace has it. If
  /// [requestId] is `true`, the headers also have `x-request-id` with the [jobId]. Call this method one time for each
  /// call.
  Map<String, String> outboundHeaders({bool requestId = false}) =>
      outboundHeadersOf(trace, requestId: requestId ? jobId : null);

  /// Gives the time to the [deadline], less the [margin], for the timeout of a call to another system.
  ///
  /// If the time is less than the margin, gives `Duration.zero`. If you do not give a [clock], the method uses the
  /// [clock] of the context.
  Duration timeLeft({Duration margin = const Duration(milliseconds: 250), Clock? clock}) =>
      timeLeftOf(clock ?? this.clock, margin, deadline)!;

  /// Adds a note to the trace of the attempt.
  void note(String key, Object? value) => _onNote?.call(key, value);

  /// Tells the progress of a job that a user watches, for example an export. The [fraction] is from 0 to 1.
  ///
  /// The runner writes the progress in its own work, and this method does not wait for the write. Thus a store with
  /// one writer, for example SQLite, does not stop the job. If many calls come before a write, the runner writes
  /// only the last one. The result of the attempt waits for the last write.
  Future<void> progress(double fraction, {String? message}) async =>
      _onProgress?.call(fraction.clamp(0, 1).toDouble(), message);

  /// Whether the caller cancelled the operation of this job.
  ///
  /// The runner finds the cancel when it writes the progress. If this is `true`, stop the work and return
  /// `JobOutcome.cancelled`. The operation stays `cancelled` in each case, and the result of the job does not change
  /// it.
  bool get cancelled => _isCancelled?.call() ?? false;

  @override
  String toString() => 'JobContext($name, $jobId, attempt $attempt)';
}

/// The handler of a job. [I] is the input that the contract of the job parses.
///
/// ```dart
/// final class CleanupHandler extends JobHandler<IncomingCleanup> {
///   const CleanupHandler(this.uploads);
///   final UploadStore uploads;
///
///   @override
///   Future<Checked<JobOutcome>> run(IncomingCleanup job, JobContext ctx) async => …;
/// }
/// ```
abstract base class JobHandler<I> {
  /// Makes the handler.
  const JobHandler();

  /// Does one attempt of the job. The input comes first, and the context second.
  ///
  /// Do not throw. Give a `Fail` for a failure. The kind of the issue tells if the runner tries again. If the method
  /// throws, the safety net gives `Unexpected`, and the runner tries again.
  Future<Checked<JobOutcome>> run(I job, JobContext ctx);
}

/// Makes the handler of a job from the dependencies [D] of the app.
typedef JobHandlerFactory<I, D> = JobHandler<I> Function(D deps);

/// A queue of jobs. Each queue has its own workers, so a slow job does not stop the jobs of other queues.
final class JobQueue {
  /// Makes the queue with the [name].
  const JobQueue(this.name);

  /// The queue of a job that does not name a queue.
  static const standard = JobQueue('standard');

  /// The name of the queue.
  final String name;

  @override
  bool operator ==(Object other) => other is JobQueue && other.name == name;

  @override
  int get hashCode => name.hashCode;

  @override
  String toString() => 'JobQueue($name)';
}

/// The options of one queue.
final class QueueOptions {
  /// Makes the options. The default [concurrency] is 1.
  const QueueOptions({this.concurrency = 1});

  /// The maximum number of attempts of the queue that run at the same time.
  final int concurrency;

  @override
  String toString() => 'QueueOptions(concurrency: $concurrency)';
}

/// A job: the third entry point of an app, next to the routes and the outbox relay.
///
/// A job has an incoming contract, one unit of work for each attempt, effects and issues, as a route has.
///
/// ```dart
/// final generateThumbnails = Job<IncomingGenerateThumbnails, ShopDeps>(
///   name: 'GenerateThumbnails',
///   incoming: IncomingGenerateThumbnails.contract,
///   create: (d) => GenerateThumbnailsHandler(d.files, d.images),
///   timeout: const Duration(minutes: 2),
/// );
/// ```
final class Job<I, D> {
  /// Makes the job.
  ///
  /// - [name]: the name of the job. Do not change it. The messages in the queue contain it.
  /// - [incoming]: the contract of the input. The engine checks the input when a handler records the job, and it
  ///   parses the input before each attempt.
  /// - [create]: makes the handler from the dependencies of the attempt.
  /// - [retry]: the attempts and the backoff after a failure that can be tried again. The default is
  ///   [defaultRetry].
  /// - [timeout]: the time limit of one attempt. The default is [defaultTimeout].
  /// - [queue]: the queue of the job. The default is `JobQueue.standard`.
  /// - [work]: the options of the unit of work of an attempt. The scope must be `WorkScope.attempt` (the default)
  ///   or `WorkScope.none`.
  const Job({
    required this.name,
    required this.incoming,
    required this.create,
    this.retry = defaultRetry,
    this.timeout = defaultTimeout,
    this.queue = JobQueue.standard,
    this.work = const WorkOptions(scope: .attempt),
  });

  /// The default retry policy: 5 attempts, and a wait from 10 seconds to 10 minutes with jitter.
  static const defaultRetry = RetryPolicy(
    maxAttempts: 5,
    backoff: Backoff.exponential(first: Duration(seconds: 10), max: Duration(minutes: 10)),
  );

  /// The default time limit of one attempt: 1 minute.
  static const defaultTimeout = Duration(minutes: 1);

  /// The name of the job.
  final String name;

  /// The contract of the input.
  final Contract<I> incoming;

  /// Makes the handler.
  final JobHandlerFactory<I, D> create;

  /// The attempts and the backoff after a failure.
  final RetryPolicy retry;

  /// The time limit of one attempt.
  final Duration timeout;

  /// The queue of the job.
  final JobQueue queue;

  /// The options of the unit of work of an attempt.
  final WorkOptions work;

  /// The scope of the unit of work of an attempt: [work] scope, or `WorkScope.attempt` if it is `null`.
  WorkScope get scope => work.scope ?? .attempt;

  @override
  String toString() => 'Job($name)';
}

/// A job that runs at the slots of a [schedule], not from an `EnqueueJob` effect.
///
/// The input of the handler is the slot: the time that the run is for, in UTC. The id of each run is
/// [slotId], so two schedulers that enqueue the same slot make only one job.
///
/// ```dart
/// final nightlyCleanup = ScheduledJob<ShopDeps>(
///   name: 'NightlyCleanup',
///   schedule: const Schedule.cron('0 3 * * *', zone: 'Australia/Brisbane'),
///   create: (d) => CleanupHandler(d.uploads, d.idempotency),
/// );
/// ```
final class ScheduledJob<D> extends Job<DateTime, D> {
  /// Makes the scheduled job.
  ///
  /// - [schedule]: the slots of the job.
  /// - [overlap]: what the scheduler does with a slot while the run of the last slot is not finished. The default
  ///   is `Overlap.skip`.
  /// - [catchUp]: what the scheduler does with the slots that it missed. The default is `CatchUp.latestOnly`.
  /// - [maxCatchUp]: the maximum number of missed slots that `CatchUp.all` runs. The default is 10.
  ///
  /// The other options are the options of [Job].
  const ScheduledJob({
    required super.name,
    required this.schedule,
    required super.create,
    this.overlap = Overlap.skip,
    this.catchUp = CatchUp.latestOnly,
    this.maxCatchUp = 10,
    super.retry,
    super.timeout,
    super.queue,
    super.work,
  }) : super(incoming: slot);

  /// The contract of the input of a scheduled job: the slot, as an RFC 3339 text in UTC.
  static const slot = Contract<DateTime>(name: 'ScheduledSlot', schema: Timestamp(), toData: slotData);

  /// Gives the Data of the [slot]: an RFC 3339 text in UTC.
  static Object? slotData(DateTime slot) => slot.toUtc().toIso8601String();

  /// The slots of the job.
  final Schedule schedule;

  /// What the scheduler does with a slot while the run of the last slot is not finished.
  final Overlap overlap;

  /// What the scheduler does with the slots that it missed.
  final CatchUp catchUp;

  /// The maximum number of missed slots that `CatchUp.all` runs.
  final int maxCatchUp;

  /// Gives the id of the run for the [slot], for example `NightlyCleanup@2026-12-08T17:00:00.000Z`.
  String slotId(DateTime slot) => '$name@${slot.toUtc().toIso8601String()}';

  @override
  String toString() => 'ScheduledJob($name, $schedule)';
}

/// All the jobs of an app, and the options of their queues.
///
/// ```dart
/// App.build(
///   jobs: JobRegistry([generateThumbnails, rebuildSearchIndex], queues: {
///     JobQueue.standard: const QueueOptions(concurrency: 10),
///     const JobQueue('emails'): const QueueOptions(concurrency: 2),
///   }),
///   …
/// );
/// ```
final class JobRegistry<D> {
  /// Makes a registry with the [jobs] and the options of the [queues].
  ///
  /// A job can use `JobQueue.standard` without options. It must not use another queue that is not in [queues].
  JobRegistry(List<Job<Object?, D>> jobs, {Map<JobQueue, QueueOptions> queues = const {}})
    : jobs = List.unmodifiable(jobs),
      queues = Map.unmodifiable(queues);

  /// A registry with no jobs.
  const JobRegistry.none() : jobs = const [], queues = const {};

  /// The jobs, in the sequence that the app gave.
  final List<Job<Object?, D>> jobs;

  /// The options of each queue.
  final Map<JobQueue, QueueOptions> queues;

  /// Gives the job with the [name], or `null` if there is no such job.
  Job<Object?, D>? named(String name) {
    for (final job in jobs) {
      if (job.name == name) return job;
    }
    return null;
  }

  /// Gives the options of [queue]. A queue that is not in [queues] gets the default options.
  QueueOptions optionsOf(JobQueue queue) => queues[queue] ?? const .new();

  /// Gives the problems of the registry, for the startup checks of `App.build`. Each problem has its kind and its
  /// reason.
  ///
  /// The checks are:
  ///
  /// - Each job has a name, and no two jobs have the same name.
  /// - The scope of the work of each job is `WorkScope.attempt` or `WorkScope.none`.
  /// - Each queue of a job is `JobQueue.standard` or is in [queues].
  /// - The timeout of each job is more than zero.
  /// - The concurrency of each queue is 1 or more.
  /// - The schedule of each scheduled job is correct, and its `maxCatchUp` is 1 or more.
  Iterable<(IssueKind, String)> problems() sync* {
    final seen = <String>{};
    for (final job in jobs) {
      if (job.name.trim().isEmpty) {
        yield (const Required(), 'a job has no name. Give each job a name that does not change.');
      } else if (!seen.add(job.name)) {
        yield (DuplicateItem(jobs.indexWhere((other) => other.name == job.name), by: 'name'), _duplicate(job));
      }
      yield* _jobProblems(job);
      if (job is ScheduledJob<D>) yield* _scheduleProblems(job);
    }
    for (final MapEntry(key: queue, value: options) in queues.entries) {
      if (options.concurrency < 1) {
        yield (
          const TooSmall(Bound(measure: .value, limit: 1)),
          'the queue ${queue.name} has the concurrency ${options.concurrency}. Give 1 or more.',
        );
      }
    }
  }

  /// Gives the problems of the scope, the queue and the timeout of the [job].
  Iterable<(IssueKind, String)> _jobProblems(Job<Object?, D> job) sync* {
    if (job.scope == .request) {
      yield (const NotOneOf(['attempt', 'none']), 'the job ${job.name} has the scope request, which is for routes.');
    }
    if (job.queue != .standard && !queues.containsKey(job.queue)) {
      yield (
        NotOneOf([
          for (final queue in {JobQueue.standard, ...queues.keys}) queue.name,
        ]),
        _queue(job),
      );
    }
    if (job.timeout <= .zero) {
      yield (
        const TooSmall(Bound(measure: .value, limit: 0, inclusive: false)),
        'the job ${job.name} has the timeout ${job.timeout}. Give a time that is more than zero.',
      );
    }
  }

  /// Gives the problems of the schedule of the [job], and of its `maxCatchUp`.
  static Iterable<(IssueKind, String)> _scheduleProblems(ScheduledJob<Object?> job) sync* {
    for (final (kind, reason) in job.schedule.problems()) {
      yield (kind, 'the job ${job.name}: $reason');
    }
    if (job.maxCatchUp < 1) {
      yield (
        const TooSmall(Bound(measure: .value, limit: 1)),
        'the job ${job.name} has the maxCatchUp ${job.maxCatchUp}. Give 1 or more.',
      );
    }
  }

  static String _duplicate(Job<Object?, Object?> job) =>
      'two jobs have the name ${job.name}. The queue finds a job by its name, so each name must be unique.';

  static String _queue(Job<Object?, Object?> job) =>
      'the job ${job.name} uses the queue ${job.queue.name}, which has no options. Add it to the queues of the '
      'JobRegistry.';

  @override
  String toString() => 'JobRegistry(${jobs.map((job) => job.name).join(', ')})';
}
