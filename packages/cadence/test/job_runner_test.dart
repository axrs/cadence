import 'dart:convert';

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:test/test.dart';

import 'support/memory_job_store.dart';

Object? _same(String value) => value;

const command = Contract<String>(name: 'IncomingCommand', schema: TextRule(minLength: 1), toData: _same);

/// An event that goes through the outbox.
final class Indexed {
  const Indexed(this.key);
  final String key;

  static const contract = Contract<Indexed>(name: 'Indexed', schema: ObjectRule(_read), toData: _toData);

  static Checked<Indexed> _read(ObjectReader f) {
    final key = f.required('key', const TextRule(minLength: 1));
    return f.build(() => Indexed(key.value));
  }

  static Object? _toData(Indexed e) => {'key': e.key};
}

/// An effect that goes after the commit.
final class Purged {
  const Purged(this.path);
  final String path;
}

/// An effect with no route.
final class Stray {
  const Stray();
}

/// The effect handlers write to this log.
final handled = <String>[];

/// Does what its input says. The handler checks that it runs in the zone of its work.
final class CommandHandler extends JobHandler<String> {
  const CommandHandler(this.deps);
  final String deps;

  @override
  Future<Checked<JobOutcome>> run(String job, JobContext ctx) async {
    ctx.note('work', Work.current?.id);
    switch (job) {
      case 'fail':
        ctx.effects.record(const Indexed('k'));
        return Fail(Issues.single(const UpstreamFailed('search')));
      case 'throw':
        throw StateError('broken');
      case 'slow':
        await Future<void>.delayed(const Duration(milliseconds: 300));
        return const Pass(JobOutcome.done());
      case 'later':
        ctx.effects.record(const Indexed('page-1'));
        return const Pass(JobOutcome.retryLater(after: Duration(minutes: 1), reason: 'next page'));
      case 'many':
        for (var i = 0; i < 3; i++) {
          ctx.effects.record(Indexed('$i'));
        }
      case 'stray':
        ctx.effects.record(const Stray());
      case 'bad-effect':
        ctx.effects.record(const Indexed(''));
      case 'enqueue':
        ctx.effects.enqueue(reindex, 'next');
      case 'purge':
        ctx.effects.record(const Purged('/search/purge'));
      default:
        ctx.effects
          ..record(Indexed(job))
          ..record(Purged('/search/$job'));
    }
    return Pass(JobOutcome.done(note: deps));
  }
}

const reindex = Job<String, String>(
  name: 'Reindex',
  incoming: command,
  create: CommandHandler.new,
  timeout: Duration(milliseconds: 100),
);

const direct = Job<String, String>(
  name: 'Direct',
  incoming: command,
  create: CommandHandler.new,
  work: WorkOptions(scope: .none),
);

final _effects = EffectRegistry<String>([
  EffectRoute.outbox<Indexed, String>(
    Indexed.contract,
    handle: (e, ctx, _) async {
      handled.add('indexed ${e.key}');
      return Checked.ok;
    },
  ),
  EffectRoute.afterCommit<Purged, String>(
    handle: (e, ctx, deps) async {
      if (e.path.endsWith('/fail')) return Fail(Issues.single(const UpstreamFailed('cdn')));
      if (e.path.endsWith('/throw')) throw StateError('cdn down');
      handled.add('purged ${e.path} with $deps');
      return Checked.ok;
    },
  ),
]);

/// Builds an app with the job `Reindex`, which writes its log lines to [lines].
App<String, String> loggedApp(List<String> lines) => App.build<String, String>(
  routes: const [],
  root: 'deps',
  work: FakeUnitOfWork<String>(),
  effects: EffectHandling(registry: _effects, outbox: (_) => FakeOutboxStore()),
  jobs: Jobs(registry: JobRegistry([reindex]), store: (_) => MemoryJobStore()),
  observability: Observability(logs: LogPolicy.json(write: lines.add)),
).valueOrNull!;

void main() {
  late FakeUnitOfWork<String> work;
  late FakeOutboxStore outbox;
  late JobRunner<String, String> runner;

  setUp(() {
    handled.clear();
    work = FakeUnitOfWork<String>();
    outbox = FakeOutboxStore();
    final app = App.build<String, String>(
      routes: const [],
      root: 'deps',
      work: work,
      effects: EffectHandling(registry: _effects, outbox: (_) => outbox),
      jobs: Jobs(registry: JobRegistry([reindex, direct]), store: (_) => MemoryJobStore()),
    ).valueOrNull!;
    runner = JobRunner.of(app, clock: MkClock(DateTime.utc(2026, 12, 8, 10)), maxEffects: 2);
  });

  QueuedJob queued(String input, {String name = 'Reindex'}) => QueuedJob(
    jobId: const JobId('job_1'),
    name: name,
    input: input,
    enqueuedAt: DateTime.utc(2026, 12, 8, 9),
    dueAt: DateTime.utc(2026, 12, 8, 9),
    traceId: 'trace_1',
  );

  List<String> appended() => [
    for (final line in outbox.log)
      if (line.startsWith('append')) line.split(' ')[1],
  ];

  group('a passed attempt', () {
    test('gives the outcome of the handler, with the number of the attempt', () async {
      final attempt = await runner.attempt(queued('p1'), attempt: 2);
      expect((attempt.passed, attempt.attempt), (true, 2));
      expect(attempt.outcome, const JobOutcome.done(note: 'deps'));
      expect(attempt.notes, {'work': 'job_1'});
    });

    test('runs in its own work, which writes, and commits', () async {
      await runner.attempt(queued('p1'), attempt: 2);
      expect(work.log, ['begin#1', 'commit#1']);
      expect(work.works.single.id, 'job_1');
      expect((work.works.single.options.scope, work.works.single.options.readOnly), (WorkScope.attempt, false));
    });

    test('adds the outbox effects with the job as the origin', () async {
      await runner.attempt(queued('p1'), attempt: 2);
      expect(appended(), ['Indexed']);
      expect(outbox.records.single.envelope.endpoint, 'Reindex');
      expect(outbox.records.single.envelope.traceId, 'trace_1');
    });

    test('delivers the afterCommit effects', () async {
      final attempt = await runner.attempt(queued('p1'), attempt: 2);
      expect(handled, ['purged /search/p1 with deps']);
      expect(attempt.effects, hasLength(2));
    });
  });

  test('retryLater commits, so the progress stays', () async {
    final attempt = await runner.attempt(queued('later'));
    expect(attempt.outcome, const JobOutcome.retryLater(after: Duration(minutes: 1), reason: 'next page'));
    expect(work.log, ['begin#1', 'commit#1']);
    expect(appended(), ['Indexed']);
  });

  test('a Fail rolls back and discards the effects', () async {
    final attempt = await runner.attempt(queued('fail'));
    expect(attempt.passed, isFalse);
    expect(attempt.issues!.single.code, 'cadence.upstream_failed');
    expect(work.log, ['begin#1', 'rollback#1']);
    expect(appended(), isEmpty);
    expect(attempt.effects, hasLength(1));
  });

  test('a throw is Unexpected, and rolls back', () async {
    final attempt = await runner.attempt(queued('throw'));
    expect(attempt.issues!.single.kind, isA<Unexpected>());
    expect(work.log, ['begin#1', 'rollback#1']);
  });

  test('an attempt over the timeout is DeadlineExceeded, and rolls back', () async {
    final attempt = await runner.attempt(queued('slow'));
    expect(attempt.issues!.single.code, 'cadence.deadline_exceeded');
    expect(work.log, ['begin#1', 'rollback#1']);
  });

  test('too many effects, an effect with no route, or a wrong effect fails the attempt', () async {
    final many = await runner.attempt(queued('many'));
    expect((many.issues!.single.code, many.issues!.single.at.pointer), ('cadence.too_large', '/effects'));
    final stray = await runner.attempt(queued('stray'));
    expect(stray.issues!.single.code, 'cadence.unregistered_effect');
    final bad = await runner.attempt(queued('bad-effect'));
    expect(bad.issues!.single.code, 'cadence.contract_violation');
    expect(work.log, ['begin#1', 'rollback#1', 'begin#2', 'rollback#2', 'begin#3', 'rollback#3']);
    expect(appended(), isEmpty);
  });

  test('a job can enqueue a job', () async {
    final attempt = await runner.attempt(queued('enqueue'));
    expect(attempt.passed, isTrue);
    expect(appended(), [EnqueueJob.routeName]);
  });

  test('an input that the contract refuses fails before the work begins', () async {
    final attempt = await runner.attempt(queued(''));
    final issue = attempt.issues!.single;
    expect((issue.code, issue.params['contract']), ('cadence.contract_violation', 'IncomingCommand'));
    expect(issue.causes!.single.code, 'cadence.too_small');
    expect(work.log, isEmpty);
  });

  test('a job that is not registered fails', () async {
    final attempt = await runner.attempt(queued('x', name: 'Gone'));
    expect((attempt.issues!.single.code, attempt.issues!.single.at.pointer), ('cadence.not_one_of', '/job'));
  });

  test('a failed begin fails the attempt', () async {
    work.failNextBegin();
    final attempt = await runner.attempt(queued('p1'));
    expect(attempt.issues!.single.code, 'cadence.unavailable');
  });

  test('a failed commit fails the attempt, and the effects after the commit do not go', () async {
    work.failNextCommit();
    final attempt = await runner.attempt(queued('p1'));
    expect(attempt.issues!.single.code, 'cadence.unavailable');
    expect(handled, isEmpty);
  });

  group('the scope none', () {
    test('runs with the dependencies outside the work, and begins no work', () async {
      final attempt = await runner.attempt(queued('purge', name: 'Direct'));
      expect(attempt.outcome, const JobOutcome.done(note: 'deps'));
      expect(attempt.notes, {'work': null});
      expect(work.log, isEmpty);
      expect(handled, ['purged /search/purge with deps']);
    });

    test('cannot add an outbox effect', () async {
      final attempt = await runner.attempt(queued('p1', name: 'Direct'));
      expect(attempt.issues!.single.kind, isA<Unexpected>());
      expect(work.log, isEmpty);
      expect(handled, isEmpty);
    });

    test('fails if the app has no dependencies outside the work', () async {
      final strict = JobRunner<String, String>(root: 'deps', jobs: JobRegistry([direct]), effects: _effects);
      final attempt = await strict.attempt(queued('purge', name: 'Direct'));
      expect(attempt.issues!.single.at.pointer, '/unbound');
      expect('$strict', 'JobRunner(1 jobs)');
    });
  });

  group('an afterCommit effect', () {
    Future<List<Map<String, Object?>>> errorsOf(String input) async {
      final lines = <String>[];
      final attempt = await JobRunner.of(
        loggedApp(lines),
        clock: MkClock(DateTime.utc(2026, 12, 8, 10)),
      ).attempt(queued(input));
      expect(attempt.outcome, const JobOutcome.done(note: 'deps'));
      return lines
          .map((line) => jsonDecode(line) as Map<String, Object?>)
          .where((line) => line['level'] == 'error' && '${line['message']}'.contains('effect'))
          .toList();
    }

    test('that fails is dropped with an error record of the job and the issues', () async {
      expect(
        (await errorsOf('x/fail')).single,
        allOf(
          containsPair('jobId', 'job_1'),
          containsPair('job', 'Reindex'),
          containsPair('failure', ['cadence.upstream_failed']),
        ),
      );
    });

    test('that throws is dropped with an error record of the error', () async {
      expect((await errorsOf('x/throw')).single, containsPair('failure', matches('cdn down')));
    });
  });
}
