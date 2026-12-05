part of 'job.dart';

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
