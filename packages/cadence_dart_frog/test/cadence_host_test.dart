import 'dart:async';
import 'dart:io';

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_dart_frog/cadence_dart_frog.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:dart_frog/dart_frog.dart' show HandlerUse;
import 'package:test/test.dart';

Object? _same(String value) => value;

const _text = Contract<String>(name: 'Note', schema: TextRule(), toData: _same);

/// The jobs that ran, by their input.
final ran = <String>[];

/// The effects that the relay delivered.
final delivered = <String>[];

final class _NoteJob extends JobHandler<String> {
  const _NoteJob();

  @override
  Future<Checked<JobOutcome>> run(String job, JobContext ctx) async {
    ran.add(job);
    return const Pass(JobOutcome.done());
  }
}

JobHandler<String> _noteJob(String _) => const _NoteJob();

const _job = Job<String, String>(name: 'Note', incoming: _text, create: _noteJob);

final _effects = EffectRegistry<String>([
  EffectRoute.outbox<String, String>(
    _text,
    handle: (note, ctx, deps) async {
      delivered.add(note);
      return Checked.ok;
    },
  ),
]);

/// Waits until [done] is `true`, for two seconds at most.
Future<void> until(bool Function() done) async {
  for (var i = 0; i < 200 && !done(); i++) {
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
  expect(done(), isTrue);
}

const _fast = RelayOptions(idle: Duration(milliseconds: 5), lease: Duration(milliseconds: 300));

void main() {
  late FakeJobStore jobStore;
  late FakeOutboxStore outbox;
  late StringBuffer out;
  late StringBuffer err;

  setUp(() {
    ran.clear();
    delivered.clear();
    jobStore = FakeJobStore();
    outbox = FakeOutboxStore();
    out = StringBuffer();
    err = StringBuffer();
  });

  Checked<App<String, String>> build() => App.build(
    routes: const [],
    root: 'deps',
    work: FakeUnitOfWork<String>(),
    effects: EffectHandling(registry: _effects, outbox: (_) => outbox),
    jobs: Jobs(registry: JobRegistry([_job]), store: (_) => jobStore),
  );

  Future<int> statusOf(HttpServer server) async {
    final client = HttpClient();
    try {
      return (await (await client.get('127.0.0.1', server.port, '/missing')).close()).statusCode;
    } finally {
      client.close(force: true);
    }
  }

  test('run builds the app, runs the jobs, serves the app, and stop stops the workers', () async {
    final host = CadenceHost<String, String>(build, jobs: true, relay: _fast, out: out, err: err);
    final server = await host.run(cadenceApp.use(host.provider), .loopbackIPv4, 0, stopOnSignals: false);
    addTearDown(() => server.close(force: true));
    expect(
      '$out',
      allOf(
        contains('Jobs: standard (1), cadence.outbox (1)'),
        contains('Outbox relay: the job cadence.outbox_relay'),
        contains('Client IP: ClientIp.socket()'),
      ),
    );
    expect(host.relayWorker, isNull, reason: 'the built-in job of the app delivers the outbox');
    expect(await statusOf(server), 404);
    final now = DateTime.now().toUtc();
    await jobStore.enqueue(
      QueuedJob(jobId: const JobId('job_1'), name: _job.name, input: 'a', enqueuedAt: now, dueAt: now),
    );
    await until(() => ran.isNotEmpty);
    expect(ran, ['a']);
    expect(await host.stop(), isTrue);
    expect(host.workers!.running, isFalse);
    expect('$err', isEmpty);
  });

  test('if the app does not build, the server opens, each request gets 503, and the issues go out one time', () async {
    final host = CadenceHost<String, String>(
      () => Fail(Issues.single(const Unavailable())),
      jobs: true,
      out: out,
      err: err,
    );
    final server = await host.run(cadenceApp.use(host.provider), .loopbackIPv4, 0, stopOnSignals: false);
    addTearDown(() => server.close(force: true));
    expect(await statusOf(server), 503);
    expect(await statusOf(server), 503);
    expect('$err'.split('did not build'), hasLength(2), reason: 'one message');
    expect(host.workers, isNull);
  });
}
