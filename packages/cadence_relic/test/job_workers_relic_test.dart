import 'dart:async';

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_relic/cadence_relic.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:test/test.dart';

Object? _same(String value) => value;

const _input = Contract<String>(name: 'IncomingText', schema: TextRule(), toData: _same);

/// The jobs that ran, by their input.
final ran = <String>[];

/// If not `null`, a job with the input `wait` waits for this completer.
Completer<void>? gate;

final class TextHandler extends JobHandler<String> {
  const TextHandler();

  @override
  Future<Checked<JobOutcome>> run(String job, JobContext ctx) async {
    if (job == 'wait') await gate!.future;
    ran.add(job);
    return const Pass(JobOutcome.done());
  }
}

final class SlotHandler extends JobHandler<DateTime> {
  const SlotHandler();

  @override
  Future<Checked<JobOutcome>> run(DateTime job, JobContext ctx) async {
    ran.add('slot ${job.toIso8601String()}');
    return const Pass(JobOutcome.done());
  }
}

JobHandler<String> _text(String _) => const TextHandler();
JobHandler<DateTime> _slot(String _) => const SlotHandler();

const standard = Job<String, String>(name: 'Standard', incoming: _input, create: _text);
const email = Job<String, String>(name: 'Email', incoming: _input, create: _text, queue: JobQueue('emails'));
const minutely = ScheduledJob<String>(name: 'Minutely', schedule: Schedule.every(Duration(minutes: 1)), create: _slot);

/// Waits until [done] is `true`, for two seconds at most.
Future<void> until(bool Function() done) async {
  for (var i = 0; i < 200 && !done(); i++) {
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
  expect(done(), isTrue);
}

void main() {
  late FakeJobStore store;
  late MkClock clock;

  setUp(() {
    ran.clear();
    gate = null;
    clock = MkClock(DateTime.utc(2026, 12, 8, 10));
    store = FakeJobStore(now: clock.now);
  });

  Checked<App<String, String>> build(List<Job<Object?, String>> jobs, {bool relay = false}) => App.build(
    routes: const [],
    root: 'deps',
    work: FakeUnitOfWork<String>(),
    effects: EffectHandling(outbox: (_) => FakeOutboxStore(), relay: relay ? const RelayJobOptions() : null),
    jobs: Jobs(
      registry: JobRegistry(jobs, queues: {const JobQueue('emails'): const QueueOptions(concurrency: 2)}),
      store: (_) => store,
    ),
  );

  group('startRelic', () {
    test('with jobs, runs the workers and stops them with the server', () async {
      final out = StringBuffer();
      final server = (await startRelic(
        () async => build([standard], relay: true),
        port: 0,
        out: out,
        jobs: true,
      )).valueOrNull!;
      expect(out.toString(), contains('Jobs: standard (1), cadence.outbox (1)'));
      expect(server.jobs!.running, isTrue);
      expect(await server.stop(), isTrue);
      expect(server.jobs!.running, isFalse);
    });

    test('without jobs, runs no workers', () async {
      final out = StringBuffer();
      final server = (await startRelic(() async => build([standard]), port: 0, out: out)).valueOrNull!;
      addTearDown(server.close);
      expect(server.jobs, isNull);
      expect(out.toString(), isNot(contains('Jobs:')));
    });
  });
}
