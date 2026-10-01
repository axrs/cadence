/// Runs one attempt of a job in its own unit of work.
library;

import 'dart:async';

import 'package:cadence_contract/cadence_contract.dart';

import '../app/app.dart';
import '../effect/effect_registry.dart';
import '../effect/effects.dart';
import '../effect/outbox_store.dart';
import '../support/clock.dart';
import '../work/unit_of_work.dart';
import '../work/work_options.dart';
import 'job.dart';
import 'job_store.dart';

/// The result of one attempt of a job.
///
/// The attempt has an [outcome] if the handler gave `Pass` and the work committed. Else it has [issues].
final class JobAttempt {
  /// Makes the result.
  const JobAttempt({
    required this.job,
    required this.attempt,
    this.outcome,
    this.issues,
    this.effects = const [],
    this.notes = const {},
  });

  /// The queued job.
  final QueuedJob job;

  /// The number of the attempt. The first attempt is 1.
  final int attempt;

  /// The outcome, or `null` if the attempt failed.
  final JobOutcome? outcome;

  /// The issues of a failed attempt, or `null` if the attempt passed.
  final Issues? issues;

  /// The effects that the handler recorded. If the attempt failed, the runner discarded them.
  final List<RecordedEffect> effects;

  /// The notes of the handler, from `JobContext.note`.
  final Map<String, Object?> notes;

  /// Whether the attempt passed. Then its work committed, and its effects went out.
  bool get passed => outcome != null;

  @override
  String toString() => 'JobAttempt(${job.name}, ${job.jobId}, attempt $attempt, ${outcome ?? issues})';
}

/// Runs the attempts of the jobs of an app. Each attempt has its own unit of work (`WorkScope.attempt`).
///
/// For one attempt, the runner does these steps:
///
/// 1. It finds the job by its name, and parses the input with the contract of the job.
/// 2. It begins a work, unless the scope of the job is `WorkScope.none`.
/// 3. It makes the handler from the dependencies of the work, and runs it before the timeout of the job.
/// 4. If the handler gives `Pass`, it adds the outbox effects in the work, and commits the work.
/// 5. If the handler gives `Fail`, throws or does not finish in time, it rolls back the work and discards the effects.
///
/// After a commit, the runner gives the `afterCommit` effects to their handlers. The relay delivers the outbox
/// effects, also the eager ones. The runner does not retry: the caller decides from the [JobAttempt]. This class
/// does not throw.
final class JobRunner<R, D> {
  /// Makes the runner.
  ///
  /// - [maxEffects]: the maximum number of effects that one attempt can record. An attempt with more effects fails
  ///   with `TooLarge` (items) at `/effects`, so one attempt does not write a very large transaction.
  JobRunner({
    required this.root,
    required this.jobs,
    required this.effects,
    this.work,
    this.outbox,
    this.unbound,
    this.clock = const Clock.system(),
    this.maxEffects = defaultMaxEffects,
  });

  /// Makes a runner with the root, the work, the outbox, the effects and the jobs of [app].
  static JobRunner<R, D> of<R, D>(App<R, D> app, {Clock clock = const Clock.system(), int maxEffects = 1000}) =>
      JobRunner<R, D>(
        root: app.root,
        jobs: app.jobs,
        effects: app.effects,
        work: app.work,
        outbox: app.outbox,
        unbound: app.unbound,
        clock: clock,
        maxEffects: maxEffects,
      );

  /// The default maximum number of effects of one attempt.
  static const defaultMaxEffects = 1000;

  /// The root of the app. Each work begins from it.
  final R root;

  /// The jobs of the app.
  final JobRegistry<D> jobs;

  /// The effect routes of the app.
  final EffectRegistry<D> effects;

  /// The unit of work of the app, or `null`.
  final UnitOfWork<R, D>? work;

  /// Gives the outbox store from the dependencies of a work, or `null`.
  final OutboxStore Function(D dependencies)? outbox;

  /// Makes the dependencies outside a work, or `null`.
  final D Function(R root)? unbound;

  /// The source of the current time.
  final Clock clock;

  /// The maximum number of effects of one attempt.
  final int maxEffects;

  /// Runs the attempt [attempt] of [job]. This method does not throw.
  Future<JobAttempt> attempt(QueuedJob job, {int attempt = 1}) async {
    final notes = <String, Object?>{};
    JobAttempt failed(Issues issues, [List<RecordedEffect> effects = const []]) =>
        JobAttempt(job: job, attempt: attempt, issues: issues, effects: effects, notes: notes);

    final definition = jobs.named(job.name);
    if (definition == null) {
      final names = [for (final job in jobs.jobs) job.name];
      return failed(Issues.of(Issue(NotOneOf(names), at: IssuePath.root / 'job', received: Recorded(job.name))));
    }
    final Object? input;
    switch (definition.incoming.parse(job.input)) {
      case Fail(:final issues):
        return failed(
          Issues.of(Issue(ContractViolation(definition.incoming.name, direction: Direction.effect), causes: issues)),
        );
      case Pass(:final value):
        input = value;
    }

    final started = clock.now();
    final deadline = started.add(definition.timeout);
    final scoped = definition.scope == WorkScope.attempt;
    Work<D>? begun;
    final D dependencies;
    try {
      if (scoped) {
        final unit = work;
        if (unit == null) return failed(Issues.single(const Required(), at: IssuePath.root / 'work'));
        final options = WorkOptions(
          scope: WorkScope.attempt,
          isolation: definition.work.isolation,
          readOnly: definition.work.readOnly ?? false,
          timeout: definition.work.timeout ?? definition.timeout,
        );
        switch (await unit.begin(root, requestId: job.jobId, options: options)) {
          case Fail(:final issues):
            return failed(issues);
          case Pass(:final value):
            begun = value;
            dependencies = value.dependencies;
        }
      } else {
        final make = unbound;
        if (make == null) return failed(Issues.single(const Required(), at: IssuePath.root / 'unbound'));
        dependencies = make(root);
      }
    } on Object catch (error, stackTrace) {
      return failed(Issues.single(Unexpected(error, stackTrace)));
    }

    final recorded = Effects(clock: clock.now);
    final ctx = JobContext(
      jobId: job.jobId,
      name: job.name,
      attempt: attempt,
      enqueuedAt: job.enqueuedAt,
      deadline: deadline,
      effects: recorded,
      clock: clock,
      onNote: (key, value) => notes[key] = value,
    );
    var committed = false;
    try {
      final result = await _run(definition, dependencies, input, ctx, begun, definition.timeout);
      final records = recorded.records;
      final JobOutcome outcome;
      switch (result) {
        case Fail(:final issues):
          return failed(issues, records);
        case Pass(:final value):
          outcome = value;
      }
      if (_check(records) case final issues?) return failed(issues, records);
      final envelopes = <EffectEnvelope>[];
      final violations = <Issue>[];
      for (final record in records) {
        final route = effects.routeFor(record.effect)!;
        if (route.delivery != EffectDelivery.outbox) continue;
        switch (route.encode(record.effect)) {
          case Fail(:final issues):
            violations.addAll(issues);
          case Pass(value: final data):
            envelopes.add(
              EffectEnvelope(
                effectId: record.effectId,
                type: route.name,
                data: data,
                eager: route.eager,
                orderingKey: route.orderingKeyOf(record.effect),
                requestId: job.jobId,
                traceId: job.traceId,
                endpoint: job.name,
                recordedAt: record.recordedAt,
              ),
            );
        }
      }
      if (violations.isNotEmpty) return failed(Issues.of(violations.first, violations.skip(1)), records);
      if (envelopes.isNotEmpty) {
        final store = outbox;
        if (begun == null || store == null) {
          return failed(
            Issues.single(
              Unexpected(
                StateError(
                  'The job ${job.name} has no unit of work or outbox, so it cannot add an outbox '
                  'effect. Give it the scope attempt.',
                ),
              ),
            ),
            records,
          );
        }
        final work = begun;
        if (await Work.runIn(work, () => store(work.dependencies).append(envelopes)) case Fail(:final issues)) {
          return failed(issues, records);
        }
      }
      if (begun != null) {
        committed = true;
        if (await begun.commit() case Fail(:final issues)) return failed(issues, records);
      }
      await _deliver(records, ctx);
      return JobAttempt(job: job, attempt: attempt, outcome: outcome, effects: records, notes: notes);
    } on Object catch (error, stackTrace) {
      return failed(Issues.single(Unexpected(error, stackTrace)), recorded.records);
    } finally {
      if (begun != null && !committed) {
        try {
          await begun.rollback();
        } on Object {
          // The attempt already failed. The work closes when its connection closes.
        }
      }
    }
  }

  /// Runs the handler in the zone of the work, before [timeout]. A throw becomes `Unexpected`, and a timeout
  /// becomes `DeadlineExceeded`.
  Future<Checked<JobOutcome>> _run(
    Job<Object?, D> job,
    D dependencies,
    Object? input,
    JobContext ctx,
    Work<D>? work,
    Duration timeout,
  ) async {
    Future<Checked<JobOutcome>> body() => Future.sync(() => job.create(dependencies).run(input, ctx));
    try {
      final running = work == null ? body() : Work.runIn(work, body);
      return await running.timeout(timeout, onTimeout: () => Fail(Issues.single(const DeadlineExceeded())));
    } on Object catch (error, stackTrace) {
      return Fail(Issues.single(Unexpected(error, stackTrace)));
    }
  }

  /// Gives the issues of the [records] that the runner cannot keep, or `null`: too many effects, or an effect that
  /// has no route.
  Issues? _check(List<RecordedEffect> records) {
    if (records.length > maxEffects) {
      return Issues.single(
        TooLarge(Bound(measure: Measure.items, limit: maxEffects)),
        at: IssuePath.root / 'effects',
        hint: Because('the attempt recorded ${records.length} effects. Enqueue the work in more jobs'),
      );
    }
    final types = {
      for (final record in records)
        if (effects.routeFor(record.effect) == null) record.effect.runtimeType,
    };
    if (types.isEmpty) return null;
    final issues = [for (final type in types) Issue(UnregisteredEffect(type))];
    return Issues.of(issues.first, issues.skip(1));
  }

  /// Gives each `afterCommit` effect in [records] to its handler, with the dependencies outside the work. This is
  /// best effort: a failure drops the effect.
  Future<void> _deliver(List<RecordedEffect> records, JobContext job) async {
    final make = unbound;
    if (make == null) return;
    for (final record in records) {
      final route = effects.routeFor(record.effect)!;
      if (route.delivery != EffectDelivery.afterCommit) continue;
      try {
        await route.handle(
          record.effect,
          EffectContext(
            effectId: record.effectId,
            type: route.name,
            requestId: job.jobId,
            recordedAt: record.recordedAt,
            deadline: job.deadline,
          ),
          make(root),
        );
      } on Object {
        // An `afterCommit` effect is best effort. The engine drops it.
      }
    }
  }

  @override
  String toString() => 'JobRunner(${jobs.jobs.length} jobs)';
}
