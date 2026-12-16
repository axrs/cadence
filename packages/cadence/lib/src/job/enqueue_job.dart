/// The effect that puts a job in the queue.
library;

import 'package:cadence_contract/cadence_contract.dart';

import '../effect/effect_registry.dart';
import '../effect/effects.dart';
import 'job.dart';
import 'job_id.dart';
import 'job_store.dart';

/// The effect that puts a job in the queue after the request commits.
///
/// A handler does not call a queue. It records this effect with `ctx.effects.enqueue`. Thus, if the request rolls
/// back, the job does not exist. The outbox keeps the effect with the data of the request, and the relay gives the
/// job to the `JobStore` of the app. The id of the effect becomes the `jobId`.
final class EnqueueJob {
  EnqueueJob._(this.job, this.input, {required this.delay, required this.dedupeKey, this.operation = false});

  /// Makes the effect for [job] with the [input].
  ///
  /// The contract of the job encodes the [input] now. If the input does not obey the contract, the request fails
  /// with `500` `ContractViolation` when it settles. A negative [delay] counts as zero.
  ///
  /// If [operation] is `true`, the job runs a long-running operation with the id of the effect.
  static EnqueueJob of<I>(
    Job<I, Object?> job,
    I input, {
    Duration delay = .zero,
    String? dedupeKey,
    bool operation = false,
  }) => ._(
    job.name,
    job.incoming.encode(input, direction: .effect),
    delay: delay.isNegative ? .zero : delay,
    dedupeKey: dedupeKey,
    operation: operation,
  );

  /// Makes the effect for [job] with an input that a step before the effect refused with the [issues].
  ///
  /// Use it if the input of the job cannot be made, for example if the JSON codec cannot write a value of it. The
  /// request fails with the [issues] when it settles, as for an input that does not obey the contract of the job.
  static EnqueueJob refused(Job<Object?, Object?> job, Issues issues) =>
      ._(job.name, Fail(issues), delay: .zero, dedupeKey: null);

  /// The name of the job.
  final String job;

  /// The Data of the input, or the issues of the contract of the job.
  final Checked<Object?> input;

  /// The time to wait after the record before a worker can run the job.
  final Duration delay;

  /// The key that stops a second job with the same name and key in the queue, or `null`.
  final String? dedupeKey;

  /// Whether the job runs a long-running operation. Then the engine adds a pending operation with the id of the
  /// effect, in the unit of work of the request. The outbox does not keep this value.
  final bool operation;

  /// The name of the effect route of the jobs.
  static const routeName = 'cadence.enqueue_job';

  @override
  bool operator ==(Object other) =>
      other is EnqueueJob &&
      other.job == job &&
      other.delay == delay &&
      other.dedupeKey == dedupeKey &&
      other.operation == operation &&
      switch ((other.input, input)) {
        (Pass(value: final a), Pass(value: final b)) => Data.equals(a, b),
        _ => false,
      };

  @override
  int get hashCode => Object.hash(job, delay, dedupeKey, operation, Data.hash(input.valueOrNull));

  @override
  String toString() => 'EnqueueJob($job${delay == .zero ? '' : ', delay $delay'})';
}

/// Records jobs as effects.
extension EnqueueJobs on Effects {
  /// Records an [EnqueueJob] effect for [job] with the [input].
  ///
  /// ```dart
  /// ctx.effects.enqueue(generateThumbnails, IncomingGenerateThumbnails(fileKey: file.key.value));
  /// ctx.effects.enqueue(sendDigest, input, delay: const Duration(minutes: 5), dedupeKey: 'digest:$userId');
  /// ```
  void enqueue<I>(Job<I, Object?> job, I input, {Duration delay = .zero, String? dedupeKey}) =>
      record(EnqueueJob.of(job, input, delay: delay, dedupeKey: dedupeKey));
}

/// Gives the built-in outbox route of the `EnqueueJob` effects of an app with the [jobs].
///
/// The route is eager. The engine gives each job to the [store] after the response. The relay gives each job that
/// the engine did not give.
EffectRoute<D> enqueueJobRoute<D>(JobRegistry<D> jobs, JobStore Function(D deps) store) {
  final names = [for (final job in jobs.jobs) job.name];
  return EffectRoute.outboxEncoded<EnqueueJob, D>(
    name: EnqueueJob.routeName,
    eager: true,
    encode: (effect) => _encode(names, effect),
    decode: (data) => _decode(names, data),
    handle: (effect, ctx, deps) => store(deps).enqueue(_queued(jobs, ctx, effect)),
  );
}

/// Gives the stored Data of the [effect]. The job must be one of the [names].
Checked<Map<String, Object?>> _encode(List<String> names, EnqueueJob effect) {
  if (!names.contains(effect.job)) return _unknown(names, effect.job);
  return effect.input.map(
    (input) => {
      'job': effect.job,
      'input': input,
      'delayMs': effect.delay.inMilliseconds,
      'dedupeKey': ?effect.dedupeKey,
    },
  );
}

/// Gives the queued job of the [effect], with the id, the time and the trace of the effect context [ctx].
QueuedJob _queued<D>(JobRegistry<D> jobs, EffectContext ctx, EnqueueJob effect) => QueuedJob(
  jobId: JobId(ctx.effectId),
  name: effect.job,
  input: effect.input.valueOrNull,
  enqueuedAt: ctx.recordedAt,
  dueAt: ctx.recordedAt.add(effect.delay),
  queue: jobs.named(effect.job)?.queue.name ?? JobQueue.standard.name,
  dedupeKey: effect.dedupeKey,
  requestId: ctx.requestId,
  traceId: ctx.traceId,
  traceparent: ctx.traceparent,
);

/// Reads the stored [data] of an `EnqueueJob` effect. The job must be one of the [names].
Checked<EnqueueJob> _decode(List<String> names, Object? data) {
  if (data is! Map<String, Object?>) return _violation(null);
  final (name, delay, key) = (data['job'], data['delayMs'] ?? 0, data['dedupeKey']);
  if (delay is! int || delay < 0 || (key != null && key is! String)) return _violation(null);
  if (name is! String || !names.contains(name)) return _unknown(names, name);
  final effect = EnqueueJob._(
    name,
    Pass(data['input']),
    delay: Duration(milliseconds: delay),
    dedupeKey: key as String?,
  );
  return Pass(effect);
}

/// Gives a `ContractViolation` of an `EnqueueJob` effect, with the [causes].
Fail<T> _violation<T>(Issues? causes) =>
    .new(Issues.of(Issue(const ContractViolation('EnqueueJob', direction: .effect), causes: causes)));

/// Gives a `ContractViolation` for the job [name] that is not one of the [names].
Fail<T> _unknown<T>(List<String> names, Object? name) =>
    _violation(Issues.of(Issue(NotOneOf(names), at: IssuePath.root / 'job', received: Recorded(name))));
