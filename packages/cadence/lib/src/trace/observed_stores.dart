part of 'dev_activity.dart';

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
  Future<Checked<void>> finish(JobId jobId, {required JobState state, String? note, int? attempt}) async {
    final result = await _inner.finish(jobId, state: state, note: note, attempt: attempt);
    if (result is Pass) _activity._change(jobId, state.name, note: note);
    return result;
  }

  @override
  Future<Checked<void>> requeue(
    JobId jobId, {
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
  Future<Checked<void>> dead(JobId jobId, {required Issues issues, int? attempt}) async {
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
  Future<Checked<void>> delivered(EffectId effectId, {int? attempt}) async {
    final result = await _inner.delivered(effectId, attempt: attempt);
    if (result is Pass) _activity._entry(effectId, 'delivered');
    return result;
  }

  @override
  Future<Checked<void>> retryLater(
    EffectId effectId, {
    required DateTime at,
    required Issues issues,
    int? attempt,
  }) async {
    final result = await _inner.retryLater(effectId, at: at, issues: issues, attempt: attempt);
    if (result is Pass) _activity._entry(effectId, 'pending', issues: issues);
    return result;
  }

  @override
  Future<Checked<void>> dead(EffectId effectId, {required Issues issues, int? attempt}) async {
    final result = await _inner.dead(effectId, issues: issues, attempt: attempt);
    if (result is Pass) _activity._entry(effectId, 'dead', issues: issues);
    return result;
  }
}
