part of 'job.dart';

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
