import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:test/test.dart';

import 'support/memory_job_store.dart';

/// Gives the slot and the `scheduledFor` of the context in its note.
final class SlotHandler extends JobHandler<DateTime> {
  const SlotHandler();

  @override
  Future<Checked<JobOutcome>> run(DateTime job, JobContext ctx) async =>
      Pass(JobOutcome.done(note: '${job.toIso8601String()} ${ctx.scheduledFor?.toIso8601String()}'));
}

JobHandler<DateTime> _create(String _) => const SlotHandler();

ScheduledJob<String> nightly({
  Overlap overlap = .skip,
  CatchUp catchUp = .latestOnly,
  int maxCatchUp = 10,
  Schedule schedule = const Schedule.cron('0 3 * * *'),
}) => ScheduledJob<String>(
  name: 'Nightly',
  schedule: schedule,
  create: _create,
  overlap: overlap,
  catchUp: catchUp,
  maxCatchUp: maxCatchUp,
);

DateTime utc(int day, [int hour = 0, int minute = 0, int second = 0]) =>
    DateTime.utc(2026, 12, day, hour, minute, second);

void main() {
  late MkClock clock;
  late FakeUnitOfWork<String> work;
  late MemoryJobStore store;

  setUp(() {
    clock = MkClock(utc(8, 10));
    work = FakeUnitOfWork<String>();
    store = MemoryJobStore(now: clock.now);
  });

  void moveTo(DateTime time) => clock.advance(time.difference(clock.now()));

  JobRunner<String, String> runnerOf(List<Job<Object?, String>> jobs) {
    final app = App.build<String, String>(
      routes: const [],
      root: 'deps',
      work: work,
      effects: EffectHandling(outbox: (_) => FakeOutboxStore(), relay: null),
      jobs: Jobs(registry: JobRegistry(jobs), store: (_) => store),
    ).valueOrNull!;
    return JobRunner.of(app, clock: clock);
  }

  Future<List<ScheduledSlot>> schedule(JobRunner<String, String> runner) async =>
      (await runner.schedule()).valueOrNull!.slots;

  test('a new job does not run the old slots', () async {
    expect(await schedule(runnerOf([nightly()])), isEmpty);
    expect(work.log, ['begin#1', 'commit#1']);
  });

  group('a slot that is due', () {
    Future<(JobRunner<String, String>, List<ScheduledSlot>)> due() async {
      final runner = runnerOf([nightly()]);
      await schedule(runner);
      moveTo(utc(9, 3, 0, 30));
      return (runner, await schedule(runner));
    }

    test('is enqueued', () async {
      final (_, slots) = await due();
      expect(slots, [ScheduledSlot('Nightly', utc(9, 3), .enqueued)]);
    });

    test('is a job with the id, the time and the input of the slot', () async {
      await due();
      final queued = store.queued.single;
      expect(queued.jobId, 'Nightly@2026-12-09T03:00:00.000Z');
      expect((queued.dueAt, queued.scheduledFor, queued.input), (utc(9, 3), utc(9, 3), '2026-12-09T03:00:00.000Z'));
    });

    test('is not enqueued again, because it is in the store', () async {
      final (runner, _) = await due();
      expect(await schedule(runner), isEmpty);
    });
  });

  test('the handler gets the slot as its input and in its context', () async {
    final runner = runnerOf([nightly()]);
    moveTo(utc(9, 3, 0, 30));
    await runner.schedule();
    final result = (await runner.runOnce()).valueOrNull!.results.single;
    expect(result.decision.note, '2026-12-09T03:00:00.000Z 2026-12-09T03:00:00.000Z');
    expect(store.jobs.values.single.state, JobState.done);
  });

  group('catch-up', () {
    Future<List<DateTime>> afterDowntime(CatchUp catchUp, {DateTime? until, int maxCatchUp = 10}) async {
      final runner = runnerOf([nightly(catchUp: catchUp, maxCatchUp: maxCatchUp)]);
      moveTo(utc(9, 3));
      await runner.schedule();
      await runner.runOnce();
      moveTo(until ?? utc(12, 10));
      return (await schedule(runner)).map((slot) => slot.slot).toList();
    }

    test('latestOnly runs one time, for the latest missed slot', () async {
      expect(await afterDowntime(.latestOnly), [utc(12, 3)]);
    });

    test('all runs each missed slot, the oldest first, to the maximum', () async {
      expect(await afterDowntime(.all), [utc(10, 3), utc(11, 3), utc(12, 3)]);
    });

    Future<List<ScheduledSlot>> allAfterDowntime(Overlap overlap) async {
      final runner = runnerOf([nightly(catchUp: .all, overlap: overlap)]);
      moveTo(utc(9, 3));
      await runner.schedule();
      await runner.runOnce();
      moveTo(utc(12, 10));
      return schedule(runner);
    }

    for (final (overlap, actions) in const <(Overlap, List<ScheduleAction>)>[
      (.skip, [.enqueued, .skipped, .skipped]),
      (.queue, [.enqueued, .deferred, .deferred]),
      (.allow, [.enqueued, .enqueued, .enqueued]),
    ]) {
      test('all applies the overlap rule ${overlap.name} between the missed slots', () async {
        expect((await allAfterDowntime(overlap)).map((slot) => slot.action), actions);
      });
    }

    test('all with skip names the open run in the note of a skipped slot', () async {
      await allAfterDowntime(.skip);
      expect(store.jobs['Nightly@2026-12-11T03:00:00.000Z']!.note, contains('2026-12-10T03:00:00.000Z'));
    });

    test('all keeps the latest slots', () async {
      expect(await afterDowntime(.all, maxCatchUp: 2), [utc(11, 3), utc(12, 3)]);
    });

    test('none runs only a slot in the grace time', () async {
      expect(await afterDowntime(.none), isEmpty);
    });

    test('none runs each slot in the grace time, not only the last', () async {
      final runner = runnerOf([
        nightly(catchUp: .none, overlap: .allow, schedule: const Schedule.every(Duration(seconds: 10))),
      ]);
      moveTo(utc(9, 3));
      await runner.schedule();
      await runner.runOnce();
      moveTo(utc(9, 3, 0, 50));
      expect((await schedule(runner)).map((slot) => slot.slot.second), [10, 20, 30, 40, 50]);
    });

    test('none runs the slot of now', () async {
      expect(await afterDowntime(.none, until: utc(12, 3, 0, 30)), [utc(12, 3)]);
    });
  });

  group('overlap', () {
    Future<List<ScheduledSlot>> whileRunning(Overlap overlap) async {
      final runner = runnerOf([nightly(overlap: overlap)]);
      moveTo(utc(9, 3));
      await runner.schedule();
      moveTo(utc(10, 3));
      return schedule(runner);
    }

    test('skip records the slot as cancelled', () async {
      expect(await whileRunning(.skip), [ScheduledSlot('Nightly', utc(10, 3), .skipped)]);
      final skipped = store.jobs['Nightly@2026-12-10T03:00:00.000Z']!;
      expect(skipped.state, JobState.cancelled);
      expect(skipped.note, 'skipped: the run for 2026-12-09T03:00:00.000Z is not finished');
    });

    test('skip does not cancel a slot that another scheduler enqueued and a worker claimed', () async {
      final slot = utc(10, 3);
      final racing = _RacingStore(now: clock.now, slot: slot);
      store = racing;
      final runner = runnerOf([nightly()]);
      moveTo(utc(9, 3));
      await runner.schedule();
      moveTo(slot);
      racing.race = true;
      expect(await schedule(runner), [ScheduledSlot('Nightly', slot, .enqueued)]);
      expect(store.jobs['Nightly@2026-12-10T03:00:00.000Z']!.state, JobState.claimed);
    });

    group('skip, while the old run is open', () {
      late JobRunner<String, String> runner;
      setUp(() async {
        runner = runnerOf([nightly()]);
        moveTo(utc(9, 3));
        await runner.schedule();
        moveTo(utc(10, 3));
        await runner.schedule();
        moveTo(utc(11, 3));
      });

      test('continues to skip after a skipped slot', () async {
        expect(await schedule(runner), [ScheduledSlot('Nightly', utc(11, 3), .skipped)]);
      });

      test('names the open run in the note of each skipped slot', () async {
        await runner.schedule();
        expect(store.jobs['Nightly@2026-12-11T03:00:00.000Z']!.note, contains('2026-12-09T03:00:00.000Z'));
      });
    });

    test('a catch-up of each slot enqueues nothing while the old run is open', () async {
      final runner = runnerOf([nightly(catchUp: .all)]);
      moveTo(utc(9, 3));
      await runner.schedule();
      moveTo(utc(10, 3));
      await runner.schedule();
      moveTo(utc(13, 10));
      final slots = await schedule(runner);
      expect(slots.map((slot) => slot.action), everyElement(ScheduleAction.skipped));
      expect(slots, hasLength(3));
    });

    test('queue enqueues the slot after the last run is finished', () async {
      expect(await whileRunning(.queue), [ScheduledSlot('Nightly', utc(10, 3), .deferred)]);
      expect(store.jobs, hasLength(1));
      final runner = runnerOf([nightly(overlap: .queue)]);
      await runner.runOnce();
      expect((await runner.schedule()).valueOrNull!.enqueued.single.slot, utc(10, 3));
    });

    test('allow enqueues the slot', () async {
      expect(await whileRunning(.allow), [ScheduledSlot('Nightly', utc(10, 3), .enqueued)]);
      expect(store.jobs, hasLength(2));
    });
  });

  test('two schedulers enqueue a slot one time', () async {
    // Each scheduler reads the store before the other writes to it, so each sees no slot.
    store = _BlindStore(now: clock.now);
    final first = runnerOf([nightly()]);
    final second = runnerOf([nightly()]);
    moveTo(utc(9, 3));
    await first.schedule();
    await second.schedule();
    expect(store.log, ['enqueue Nightly@2026-12-09T03:00:00.000Z', 'enqueue Nightly@2026-12-09T03:00:00.000Z skipped']);
  });

  test('a fail of the store rolls back, and the report has the issues', () async {
    final runner = JobRunner<String, String>(
      root: 'deps',
      jobs: JobRegistry([nightly()]),
      effects: EffectRegistry<String>(const []),
      work: work,
      store: (_) => _FailingStore(),
      clock: clock,
    );
    expect((await runner.schedule()).issuesOrNull!.single.code, 'cadence.unavailable');
    expect(work.log, ['begin#1', 'rollback#1']);
  });

  test('the next slot of all the scheduled jobs', () {
    final runner = runnerOf([
      nightly(),
      const ScheduledJob<String>(name: 'Often', schedule: Schedule.every(Duration(hours: 4)), create: _create),
    ]);
    expect(runner.nextSlot(utc(8, 10)), utc(8, 12));
    expect(runner.nextSlot(utc(8, 23)), utc(9));
    expect(runnerOf(const []).nextSlot(utc(8, 10)), isNull);
  });

  test('App.build tells each problem of a schedule', () {
    final issues = App.build<String, String>(
      routes: const [],
      root: 'deps',
      work: work,
      effects: EffectHandling(outbox: (_) => FakeOutboxStore()),
      jobs: Jobs(
        registry: JobRegistry([nightly(schedule: const Schedule.cron('0 3 * *', zone: 'Mars/Base'), maxCatchUp: 0)]),
        store: (_) => store,
      ),
    ).issuesOrNull!;
    expect(issues.map((issue) => issue.code), [
      'cadence.invalid_format',
      'cadence.invalid_format',
      'cadence.too_small',
    ]);
    expect(issues.map((issue) => issue.at.pointer).toSet(), {'/settings/jobs'});
  });

  test('a scheduled job tells its schedule', () {
    expect('${nightly()}', 'ScheduledJob(Nightly, Schedule.cron(0 3 * * *, UTC))');
    expect(nightly().slotId(DateTime.utc(2026, 12, 9, 3)), 'Nightly@2026-12-09T03:00:00.000Z');
    expect('${ScheduleReport(const [])}', 'ScheduleReport(0 slots)');
  });
}

final class _FailingStore extends MemoryJobStore {
  @override
  Future<Checked<ScheduledRun?>> lastScheduled(String name) async => Fail(Issues.single(const Unavailable()));
}

final class _BlindStore extends MemoryJobStore {
  _BlindStore({super.now});

  @override
  Future<Checked<ScheduledRun?>> lastScheduled(String name) async => const Pass(null);
}

/// A store where another scheduler enqueues the [slot], and a worker claims it, after this scheduler reads the last
/// run.
final class _RacingStore extends MemoryJobStore {
  _RacingStore({required super.now, required this.slot});

  final DateTime slot;
  bool race = false;

  @override
  Future<Checked<ScheduledRun?>> lastScheduled(String name) async {
    final last = await super.lastScheduled(name);
    if (race) {
      race = false;
      await enqueue(
        QueuedJob(
          jobId: JobId('$name@${slot.toIso8601String()}'),
          name: name,
          input: ScheduledJob.slotData(slot),
          enqueuedAt: slot,
          dueAt: slot,
          queue: 'default',
          scheduledFor: slot,
        ),
      );
      jobs['$name@${slot.toIso8601String()}']!
        ..state = .claimed
        ..attempts = 1;
    }
    return last;
  }
}
