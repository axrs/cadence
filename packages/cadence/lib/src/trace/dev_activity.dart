/// What the job workers and the outbox relay of a dev server did, for the trace explorer.
library;

import 'package:cadence_contract/cadence_contract.dart';

import '../effect/outbox_store.dart';
import '../job/job.dart';
import '../job/job_runner.dart';
import '../job/job_store.dart';
import '../job/outbox_relay_job.dart';
import '../support/clock.dart';

/// Records what the job workers and the outbox relay of a dev server did. The routes of `devToolRoutes` show it.
///
/// The stores of jobs and of the outbox have no method that lists their entries. Thus this class records the calls
/// of one `JobRunner` to its stores:
///
/// - The jobs that the runner enqueued, claimed, finished, put in the queue again, or made dead.
/// - The outbox entries that the relay claimed, delivered, put back, or made dead.
///
/// An outbox entry that a request appended is not in the list until the relay claims it. The records start when the
/// dev server starts, and the oldest record goes when the list is full.
///
/// ```dart
/// final activity = DevActivity();
/// final runner = activity.observe(JobRunner.of(app));
/// ```
final class DevActivity {
  /// Makes the record. Each list keeps a maximum of [capacity] entries.
  DevActivity({this.capacity = 500, this.clock = const Clock.system()});

  /// The maximum number of jobs, and of outbox entries, that the record keeps.
  final int capacity;

  /// Gives the time of each record.
  final Clock clock;

  final _jobs = <String, Map<String, Object?>>{};
  final _entries = <String, Map<String, Object?>>{};
  List<Map<String, Object?>> _registry = const [];
  Future<JobAttempt> Function(QueuedJob job)? _attempt;

  /// The jobs of the observed runner, as Data: the name, the queue, the timeout and, for a scheduled job, the
  /// schedule.
  List<Map<String, Object?>> get registry => _registry;

  /// The recorded jobs, as Data, the newest change first.
  List<Map<String, Object?>> get jobs => _jobs.values.toList().reversed.toList();

  /// The recorded outbox entries, as Data, the newest change first.
  List<Map<String, Object?>> get outbox => _entries.values.toList().reversed.toList();

  /// Gives a runner that is the same as [runner], but its stores record their calls here.
  ///
  /// The relay job of the outbox also gets a store that records its calls. Use the runner that this method gives
  /// for the workers. Call this method again for each new runner, for example after a reload.
  JobRunner<R, D> observe<R, D>(JobRunner<R, D> runner) {
    final store = runner.store;
    final outbox = runner.outbox;
    final observed = JobRunner<R, D>(
      root: runner.root,
      jobs: JobRegistry([for (final job in runner.jobs.jobs) _observeRelay<R, D>(job)], queues: runner.jobs.queues),
      effects: runner.effects,
      work: runner.work,
      outbox: outbox == null ? null : (dependencies) => _ObservedOutbox(outbox(dependencies), this),
      unbound: runner.unbound,
      store: store == null ? null : (dependencies) => _ObservedJobs(store(dependencies), this),
      operations: runner.operationsBuilder,
      clock: runner.clock,
      maxEffects: runner.maxEffects,
      lease: runner.lease,
      logger: runner.logger,
      spans: runner.spans,
    );
    _registry = [
      for (final job in runner.jobs.jobs)
        {
          'name': job.name,
          'queue': job.queue.name,
          'timeout': job.timeout.inMicroseconds,
          'maxAttempts': job.retry.maxAttempts,
          if (job is ScheduledJob<D>) 'schedule': job.schedule.toString(),
          if (job is ScheduledJob<D>) 'next': job.schedule.next(clock.now())?.toUtc().toIso8601String(),
        },
    ];
    _attempt = observed.attempt;
    return observed;
  }

  /// Runs one attempt of the scheduled job [name] now, for the slot of the current time. The job store does not get
  /// the job, so the attempt does not change the queue.
  ///
  /// If no runner is observed, or it has no scheduled job [name], gives `Fail` with `NotFound`.
  Future<Checked<Map<String, Object?>>> runNow(String name) async {
    final attempt = _attempt;
    final scheduled = _registry.any((job) => job['name'] == name && job.containsKey('schedule'));
    if (attempt == null || !scheduled) return Fail(Issues.single(NotFound('job', name)));
    final now = clock.now().toUtc();
    final job = QueuedJob(
      jobId: '$name@${now.toIso8601String()}/now',
      name: name,
      input: ScheduledJob.slotData(now),
      enqueuedAt: now,
      dueAt: now,
      scheduledFor: now,
    );
    final result = await attempt(job);
    final issues = result.issues;
    _job(job, issues == null ? _outcome(result.outcome) : 'failed', attempt: 1, issues: issues);
    return Pass(_jobs[job.jobId]!);
  }

  static String _outcome(JobOutcome? outcome) => switch (outcome) {
    JobRetryLater() => 'queued',
    JobCancelled() => 'cancelled',
    JobDone() || null => 'done',
  };

  Job<Object?, D> _observeRelay<R, D>(Job<Object?, D> job) {
    if (job is! ScheduledJob<D> || job.name != RelayJobOptions.name) return job;
    return ScheduledJob<D>(
      name: job.name,
      schedule: job.schedule,
      overlap: job.overlap,
      catchUp: job.catchUp,
      maxCatchUp: job.maxCatchUp,
      retry: job.retry,
      timeout: job.timeout,
      queue: job.queue,
      work: job.work,
      create: (dependencies) => switch (job.create(dependencies)) {
        final OutboxRelayHandler<R, D> relay => OutboxRelayHandler<R, D>(
          root: relay.root,
          work: relay.work,
          outbox: (dependencies) => _ObservedOutbox(relay.outbox(dependencies), this),
          effects: relay.effects,
          options: relay.options,
        ),
        final other => other,
      },
    );
  }

  void _job(QueuedJob job, String state, {int? attempt, Issues? issues, String? note}) => _put(_jobs, job.jobId, {
    'jobId': job.jobId,
    'name': job.name,
    'queue': job.queue,
    'state': state,
    'attempt': ?attempt ?? _jobs[job.jobId]?['attempt'],
    'enqueuedAt': job.enqueuedAt.toUtc().toIso8601String(),
    'dueAt': job.dueAt.toUtc().toIso8601String(),
    'requestId': ?job.requestId,
    'issues': ?_codes(issues),
    'note': ?note,
  });

  void _change(String jobId, String state, {Issues? issues, String? note, DateTime? dueAt}) {
    final known = _jobs[jobId];
    _put(_jobs, jobId, {
      ...?known,
      'jobId': jobId,
      'state': state,
      'issues': ?_codes(issues),
      'note': ?note,
      'dueAt': ?dueAt?.toUtc().toIso8601String(),
    });
  }

  void _entry(String effectId, String state, {OutboxEntry? entry, Issues? issues}) {
    final envelope = entry?.envelope;
    _put(_entries, effectId, {
      ...?_entries[effectId],
      'effectId': effectId,
      'type': ?envelope?.type,
      'endpoint': ?envelope?.endpoint,
      'requestId': ?envelope?.requestId,
      'recordedAt': ?envelope?.recordedAt.toUtc().toIso8601String(),
      'attempt': ?entry?.attempt,
      'state': state,
      'issues': ?_codes(issues),
    });
  }

  void _put(Map<String, Map<String, Object?>> into, String key, Map<String, Object?> data) {
    into
      ..remove(key)
      ..[key] = {...data, 'changedAt': clock.now().toUtc().toIso8601String()};
    while (into.length > capacity) {
      into.remove(into.keys.first);
    }
  }

  static List<String>? _codes(Issues? issues) => issues == null ? null : [for (final issue in issues) issue.code];
}

/// A job store that records the calls that pass.
final class _ObservedJobs implements JobStore {
  _ObservedJobs(this._inner, this._activity);

  final JobStore _inner;
  final DevActivity _activity;

  @override
  Future<Checked<void>> enqueue(QueuedJob job) async {
    final result = await _inner.enqueue(job);
    if (result is Pass) _activity._job(job, 'queued');
    return result;
  }

  @override
  Future<Checked<List<ClaimedJob>>> claim({required String queue, required int limit, required Duration lease}) async {
    final result = await _inner.claim(queue: queue, limit: limit, lease: lease);
    for (final claimed in result.valueOrNull ?? const <ClaimedJob>[]) {
      _activity._job(claimed.job, 'claimed', attempt: claimed.attempt, issues: claimed.issues);
    }
    return result;
  }

  @override
  Future<Checked<void>> finish(String jobId, {required JobState state, String? note, int? attempt}) async {
    final result = await _inner.finish(jobId, state: state, note: note, attempt: attempt);
    if (result is Pass) _activity._change(jobId, state.name, note: note);
    return result;
  }

  @override
  Future<Checked<void>> requeue(
    String jobId, {
    required DateTime at,
    Issues? issues,
    bool countsAttempt = true,
    int? attempt,
  }) async {
    final result = await _inner.requeue(jobId, at: at, issues: issues, countsAttempt: countsAttempt, attempt: attempt);
    if (result is Pass) _activity._change(jobId, 'queued', issues: issues, dueAt: at);
    return result;
  }

  @override
  Future<Checked<void>> dead(String jobId, {required Issues issues, int? attempt}) async {
    final result = await _inner.dead(jobId, issues: issues, attempt: attempt);
    if (result is Pass) _activity._change(jobId, 'dead', issues: issues);
    return result;
  }

  @override
  Future<Checked<ScheduledRun?>> lastScheduled(String name) => _inner.lastScheduled(name);
}

/// An outbox store that records the calls that pass.
final class _ObservedOutbox implements OutboxStore {
  _ObservedOutbox(this._inner, this._activity);

  final OutboxStore _inner;
  final DevActivity _activity;

  @override
  Future<Checked<void>> append(List<EffectEnvelope> envelopes) async {
    final result = await _inner.append(envelopes);
    if (result is Pass) {
      for (final envelope in envelopes) {
        _activity._entry(envelope.effectId, 'pending', entry: OutboxEntry(envelope, attempt: 0));
      }
    }
    return result;
  }

  @override
  Future<Checked<List<OutboxEntry>>> claim({
    required int limit,
    required Duration lease,
    required Duration eagerGrace,
  }) async {
    final result = await _inner.claim(limit: limit, lease: lease, eagerGrace: eagerGrace);
    for (final entry in result.valueOrNull ?? const <OutboxEntry>[]) {
      _activity._entry(entry.envelope.effectId, 'claimed', entry: entry, issues: entry.issues);
    }
    return result;
  }

  @override
  Future<Checked<void>> delivered(String effectId, {int? attempt}) async {
    final result = await _inner.delivered(effectId, attempt: attempt);
    if (result is Pass) _activity._entry(effectId, 'delivered');
    return result;
  }

  @override
  Future<Checked<void>> retryLater(
    String effectId, {
    required DateTime at,
    required Issues issues,
    int? attempt,
  }) async {
    final result = await _inner.retryLater(effectId, at: at, issues: issues, attempt: attempt);
    if (result is Pass) _activity._entry(effectId, 'pending', issues: issues);
    return result;
  }

  @override
  Future<Checked<void>> dead(String effectId, {required Issues issues, int? attempt}) async {
    final result = await _inner.dead(effectId, issues: issues, attempt: attempt);
    if (result is Pass) _activity._entry(effectId, 'dead', issues: issues);
    return result;
  }
}
