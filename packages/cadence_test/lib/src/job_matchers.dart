/// The matchers and the checks for jobs, and `JobProbe`, which tests one job handler.
library;

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:matcher/matcher.dart';

import 'contract_tests.dart';
import 'mk_clock.dart';
import 'mk_jobs.dart';

/// Matches a `QueuedJob` of [job] whose input parses with the contract of [job]. Add checks of the input with
/// `having`:
///
/// ```dart
/// expect(app.jobs.queued, [isJob(generateThumbnails).having((j) => j.sizes, 'sizes', [128, 512])]);
/// ```
JobMatcher<I> isJob<I>(Job<I, Object?> job) => ._(job, const []);

/// The matcher that `isJob` gives.
final class JobMatcher<I> extends Matcher {
  const JobMatcher._(this._job, this._features);

  final Job<I, Object?> _job;
  final List<(Object? Function(I input), String, Matcher)> _features;

  /// Gives a matcher that also checks the [feature] of the input with [matcher]. The [description] names it.
  JobMatcher<I> having(Object? Function(I input) feature, String description, Object? matcher) =>
      ._(_job, [..._features, (feature, description, wrapMatcher(matcher))]);

  @override
  bool matches(Object? item, Map<Object?, Object?> matchState) {
    if (item is! QueuedJob) return false;
    final failed = _failureOf(item);
    if (failed != null) matchState['failed'] = failed;
    return failed == null;
  }

  /// Gives the reason that the [item] does not match, or `null` if it matches.
  String? _failureOf(QueuedJob item) {
    if (item.name != _job.name) return 'has the name ${item.name}';
    return switch (_job.incoming.parse(item.input)) {
      Fail(:final issues) => 'has an input that does not parse: ${[for (final issue in issues) issue.code]}',
      Pass(:final value) => _featureFailure(value),
    };
  }

  /// Gives the first feature of the [input] that does not match, or `null` if each feature matches.
  String? _featureFailure(I input) {
    for (final (feature, name, matcher) in _features) {
      final value = feature(input);
      // A `StringDescription` gives the text of its description.
      // ignore: avoid-default-tostring
      if (!matcher.matches(value, {})) return 'has $name ${StringDescription().addDescriptionOf(value)}';
    }
    return null;
  }

  @override
  Description describe(Description description) {
    description.add('a queued job ${_job.name}');
    for (final (_, name, matcher) in _features) {
      description.add(' with $name ').addDescriptionOf(matcher);
    }
    return description;
  }

  @override
  Description describeMismatch(
    Object? item,
    Description mismatchDescription,
    Map<Object?, Object?> matchState,
    bool verbose,
  ) => item is QueuedJob
      ? mismatchDescription.add('${matchState['failed'] ?? 'null'}')
      : mismatchDescription.add('is not a QueuedJob');
}

/// Matches an `MkJobReport` with one attempt or more, where each attempt is `done`.
const Matcher allJobsDone = _AllJobsDone();

final class _AllJobsDone extends Matcher {
  const _AllJobsDone();

  @override
  bool matches(Object? item, Map<Object?, Object?> matchState) =>
      item is MkJobReport && item.results.isNotEmpty && item.results.every((r) => r.decision.next == .done);

  @override
  Description describe(Description description) => description.add('a report where each job is done');

  @override
  Description describeMismatch(Object? item, Description mismatch, Map<Object?, Object?> matchState, bool verbose) {
    if (item is! MkJobReport) return mismatch.add('is not an MkJobReport');
    if (item.results.isEmpty) return mismatch.add('ran no job');
    final other = [
      for (final result in item.results)
        if (result.decision.next != .done)
          '${result.attempt.job.name} is ${result.decision.next.name}'
              '${result.attempt.issues == null ? '' : ' with ${[for (final issue in result.attempt.issues!) issue.code]}'}',
    ];
    return mismatch.add(other.join(', '));
  }
}

/// Checks that the contract of each job of [app] gives the same input back, with [arbitrary] samples each.
///
/// A job input goes into the store as Data, and the runner parses it before each attempt. Thus a contract that does
/// not give the same value back changes the input of a job. The [seed] makes the samples the same on each run.
void expectJobContracts(App<Object?, Object?> app, {int arbitrary = 20, int seed = 0}) {
  for (final job in app.jobRegistry.jobs) {
    expectRoundTrip(job.incoming, const [], arbitrary: arbitrary, seed: seed, codecs: const []);
  }
}

/// Tests one job handler with no app, as `HandlerProbe` tests a route handler.
///
/// ```dart
/// final probe = JobProbe(GenerateThumbnailsHandler(files, images));
/// expect(await probe.run(input, attempt: 3), isPass);
/// expect(probe.effects, hasLength(2));
/// ```
final class JobProbe<I> {
  /// Makes the probe for the [handler]. The jobs of the probe have the [name].
  JobProbe(this.handler, {this.name = 'Probe', MkClock? clock, this.timeout = Job.defaultTimeout})
    : clock = clock ?? MkClock(DateTime.utc(2026));

  /// The handler that the probe tests.
  final JobHandler<I> handler;

  /// The name of the job in the context.
  final String name;

  /// The clock of the context.
  final MkClock clock;

  /// The time from the start of an attempt to its deadline.
  final Duration timeout;

  /// The context of the last [run], or `null` before the first run.
  JobContext? get lastContext => _lastContext;
  JobContext? _lastContext;

  /// The notes of the last [run].
  final Map<String, Object?> notes = {};

  /// The effects that the handler recorded in the last [run].
  List<RecordedEffect> get effects => lastContext?.effects.records ?? const [];

  /// Calls the handler with the [input], as the attempt [attempt], and gives its result.
  ///
  /// If the handler throws, gives a `Fail` with `Unexpected`, as the runner does. The probe does not parse the
  /// input, begin a unit of work or deliver effects.
  Future<Checked<JobOutcome>> run(I input, {int attempt = 1, String jobId = 'job_1', DateTime? scheduledFor}) async {
    notes.clear();
    final now = clock.now();
    final ctx = JobContext(
      jobId: JobId(jobId),
      name: name,
      attempt: attempt,
      enqueuedAt: now,
      deadline: now.add(timeout),
      effects: Effects(clock: clock.now),
      clock: clock,
      scheduledFor: scheduledFor,
      onNote: (key, value) => notes[key] = value,
    );
    _lastContext = ctx;
    try {
      return await handler.run(input, ctx);
    } on Object catch (error, stackTrace) {
      return Fail(Issues.single(Unexpected(error, stackTrace)));
    }
  }

  @override
  String toString() => 'JobProbe($name)';
}
