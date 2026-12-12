part of 'job_runner.dart';

/// The values of one attempt that the steps of the attempt read.
///
/// - `job`: the queued job.
/// - `attempt`: the number of the attempt, from 1.
/// - `span`: the span of the attempt. The effects link to it.
/// - `operation`: the operation of the job, or `null`.
/// - `record`: if not `null`, the runner calls it after a passed handler, in the work and before the commit.
typedef _AttemptContext<D> = ({
  QueuedJob job,
  int attempt,
  SpanContext span,
  _Operation? operation,
  Future<Checked<void>> Function(D deps, JobOutcome outcome)? record,
});

/// The handler of an attempt: the definition of the job, the dependencies, and the work, or `null`.
typedef _Running<D> = ({Job<Object?, D> job, D deps, Work<D>? work});

/// One attempt of a job: the work or the unbound dependencies, the run of the handler, and the commit.
final class _JobRun<R, D> {
  _JobRun(this.runner, this.at);

  final JobRunner<R, D> runner;
  final _AttemptContext<D> at;

  /// The notes of the handler.
  final Map<String, Object?> notes = {};

  /// Has the work of the attempt, if the job has the scope `attempt`.
  final List<Work<D>> _begun = [];

  /// Has the work when it commits. Then the work does not roll back.
  final Set<Work<D>> _committing = {};

  /// The definition of the job.
  late final Job<Object?, D> definition;

  /// The dependencies of the handler.
  late final D deps;

  /// The time after which the handler stops.
  late final DateTime deadline;

  /// The effects that the handler records.
  late final Effects recorded = Effects(clock: runner.clock.now);

  /// The context of the handler.
  late final JobContext ctx = _contextOf();

  /// The origin of the effects of the attempt.
  late final EffectOrigin origin = EffectOrigin.job(
    id: at.job.jobId,
    endpoint: at.job.name,
    logger: ctx.logger,
    traceId: at.job.traceId,
    traceparent: at.span.traceparent,
    deadline: deadline,
  );

  Work<D>? get begun => _begun.lastOrNull;

  /// Gives a failed attempt with the [issues] and the [effects].
  JobAttempt failed(Issues issues, {List<RecordedEffect> effects = const []}) =>
      .new(job: at.job, attempt: at.attempt, issues: issues, effects: effects, notes: notes);

  /// Opens the dependencies of the [job], runs it with the [input], and settles the attempt.
  ///
  /// If the work did not commit, it rolls back, also if a step throws.
  Future<JobAttempt> start(Job<Object?, D> job, Object? input) async {
    definition = job;
    deadline = runner.clock.now().add(job.timeout);
    switch (await _open()) {
      case Fail(:final issues):
        return failed(issues);
      case Pass(:final value):
        deps = value;
    }
    try {
      return await _settle(input);
    } on Object catch (error, stackTrace) {
      return failed(Issues.single(Unexpected(error, stackTrace)), effects: recorded.records);
    } finally {
      await _rollback();
    }
  }

  /// Gives the dependencies of the handler: from a new work for the scope `attempt`, else from `unbound`.
  Future<Checked<D>> _open() async {
    try {
      if (definition.scope != .attempt) {
        final make = runner.unbound;
        if (make == null) return Fail(Issues.single(const Required(), at: IssuePath.root / 'unbound'));
        return Pass(make(runner.root));
      }
      final unit = runner.work;
      if (unit == null) return Fail(Issues.single(const Required(), at: IssuePath.root / 'work'));
      final begun = await unit.begin(runner.root, requestId: at.job.jobId, options: _options());
      return begun.map((work) => (_begun..add(work)).last.deps);
    } on Object catch (error, stackTrace) {
      return Fail(Issues.single(Unexpected(error, stackTrace)));
    }
  }

  /// Gives the options of the work of the attempt.
  WorkOptions _options() => WorkOptions(
    scope: .attempt,
    isolation: definition.work.isolation,
    readOnly: definition.work.readOnly ?? false,
    timeout: definition.work.timeout ?? definition.timeout,
  );

  /// Gives the context of the handler.
  JobContext _contextOf() {
    final (job, operation) = (at.job, at.operation);
    return JobContext(
      jobId: job.jobId,
      name: job.name,
      attempt: at.attempt,
      enqueuedAt: job.enqueuedAt,
      scheduledFor: job.scheduledFor,
      deadline: deadline,
      effects: recorded,
      clock: runner.clock,
      trace: at.span,
      onNote: (key, value) => notes[key] = value,
      onProgress: runner._progressOf(job.jobId, operation),
      isCancelled: operation == null ? null : () => operation.cancelled,
      logger: runner.logger.child({'requestId': ?job.requestId, 'traceId': ?job.traceId}),
    );
  }

  /// Runs the handler with the [input], commits the work, and delivers the `afterCommit` effects.
  Future<JobAttempt> _settle(Object? input) async {
    final result = await runner._run((job: definition, deps: deps, work: begun), ctx, input);
    final records = recorded.records;
    switch (result) {
      case Fail(:final issues):
        return failed(issues, effects: records);
      case Pass(value: final outcome):
        if (await _commit(outcome, records) case final issues?) return failed(issues, effects: records);
        await _deliver(records);
        return JobAttempt(job: at.job, attempt: at.attempt, outcome: outcome, effects: records, notes: notes);
    }
  }

  /// Checks the effects, adds the outbox effects, records the [outcome], and commits the work. Gives the issues of
  /// the first step that fails, or `null`.
  Future<Issues?> _commit(JobOutcome outcome, List<RecordedEffect> records) async {
    if (runner._settler.check(.job, records) case final issues?) return issues;
    switch (runner._settler.envelopes(origin, records)) {
      case Fail(:final issues):
        return issues;
      case Pass(value: final envelopes):
        if (await _append(envelopes) case Fail(:final issues)) return issues;
    }
    if (await _record(outcome) case Fail(:final issues)) return issues;
    final begun = this.begun;
    if (begun == null) return null;
    _committing.add(begun);
    return (await begun.commit()).issuesOrNull;
  }

  /// Adds the [envelopes] to the outbox in the work. A job with no work or no outbox cannot add them.
  Future<Checked<void>> _append(List<EffectEnvelope> envelopes) async {
    if (envelopes.isEmpty) return Checked.ok;
    final (begun, store) = (this.begun, runner.outbox);
    if (begun == null || store == null) return Fail(Issues.single(Unexpected(_noOutbox(at.job))));
    return Work.runIn(begun, () => store(begun.deps).append(envelopes));
  }

  /// Calls the `record` of the attempt with the [outcome], in the work and before the commit.
  Future<Checked<void>> _record(JobOutcome outcome) async {
    final (record, begun) = (at.record, this.begun);
    if (record == null) return Checked.ok;
    return begun == null ? record(deps, outcome) : Work.runIn(begun, () => record(deps, outcome));
  }

  /// Gives the `afterCommit` effects of the [records] to their handlers, with the unbound dependencies.
  Future<void> _deliver(List<RecordedEffect> records) async {
    final make = runner.unbound;
    if (make == null) return;
    await runner._settler.deliver(
      origin,
      records,
      deps: () => make(runner.root),
      thrown: (error, _) => ctx.logger.error(
        'An effect handler failed after the commit. The engine dropped the effect.',
        fields: {'jobId': at.job.jobId, 'job': at.job.name, 'failure': '$error'},
      ),
    );
  }

  /// Rolls back the work, if it did not commit. The attempt already failed, so an error of the rollback is ignored.
  /// The work closes when its connection closes.
  Future<void> _rollback() async {
    final begun = this.begun;
    if (begun == null || _committing.contains(begun)) return;
    try {
      await begun.rollback();
    } on Object {
      // The attempt already failed.
    }
  }
}

/// The steps of [JobRunner] that make one attempt of a job and its span.
extension _AttemptSteps<R, D> on JobRunner<R, D> {
  /// Runs one attempt. If [record] is not `null`, the runner calls it after a passed handler, in the work of the
  /// attempt and before the commit.
  Future<JobAttempt> _attempt(
    QueuedJob job,
    int attempt,
    Future<Checked<void>> Function(D deps, JobOutcome outcome)? record, {
    _Operation? operation,
  }) async {
    final (span, started) = (SpanContext.of(null), clock.now());
    final result = await _attemptIn((job: job, attempt: attempt, span: span, operation: operation, record: record));
    try {
      spans.record(_spanOf(span, result, started: started));
    } on Object {
      // Drop the span. A span must not stop the job.
    }
    return result;
  }

  /// Gives the span of the attempt [result], which started at [started].
  Span _spanOf(SpanContext span, JobAttempt result, {required DateTime started}) {
    final job = result.job;
    final link = SpanContext.tryParse(job.traceparent);
    return Span(
      name: 'cadence.job ${job.name}',
      kind: .consumer,
      traceId: span.traceId,
      spanId: span.spanId,
      start: started,
      end: clock.now(),
      error: !result.passed,
      attributes: {
        'cadence.job': job.name,
        'cadence.job_id': job.jobId,
        'cadence.attempt': result.attempt,
        'cadence.queue': job.queue,
        'cadence.request_id': ?job.requestId,
        if (result.issues case final issues?) 'cadence.issue_codes': logger.redaction.codes(issues),
      },
      links: [if (link != null) SpanLink(link.traceId, link.spanId)],
    );
  }

  /// Runs one attempt of [at] in the span of [at]. The effects of the attempt link to that span.
  ///
  /// A job with no definition, or with input that does not parse, fails before it runs.
  Future<JobAttempt> _attemptIn(_AttemptContext<D> at) async {
    final run = _JobRun<R, D>(this, at);
    final job = at.job;
    final definition = jobs.named(job.name);
    if (definition == null) {
      final names = [for (final job in jobs.jobs) job.name];
      return run.failed(Issues.of(Issue(NotOneOf(names), at: IssuePath.root / 'job', received: Recorded(job.name))));
    }
    return switch (definition.incoming.parse(job.input)) {
      Fail(:final issues) => run.failed(
        Issues.of(Issue(ContractViolation(definition.incoming.name, direction: .effect), causes: issues)),
      ),
      Pass(value: final input) => run.start(definition, input),
    };
  }

  /// Runs the handler of [running] with [input], in the zone of its work, before the timeout of the job. A throw
  /// becomes `Unexpected`, and a timeout becomes `DeadlineExceeded`.
  Future<Checked<JobOutcome>> _run(_Running<D> running, JobContext ctx, Object? input) async {
    final (:job, :deps, :work) = running;
    Future<Checked<JobOutcome>> body() => .sync(() => job.create(deps).run(input, ctx));
    try {
      final future = work == null ? body() : Work.runIn(work, body);
      return await future.timeout(job.timeout, onTimeout: () => Fail(Issues.single(const DeadlineExceeded())));
    } on Object catch (error, stackTrace) {
      return Fail(Issues.single(Unexpected(error, stackTrace)));
    }
  }
}

/// Gives the error for the [job] that adds an outbox effect with no unit of work or no outbox.
StateError _noOutbox(QueuedJob job) => StateError(
  'The job ${job.name} has no unit of work or outbox, so it cannot add an outbox effect. Give it the scope attempt.',
);
