import 'dart:async';
import 'dart:io';

import 'package:cadence/cadence.dart' hide RequestContext;
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_dart_frog/cadence_dart_frog.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:dart_frog/dart_frog.dart' as frog show RequestContext, Response;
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

EffectEnvelope _envelope(String id) => EffectEnvelope(
  effectId: id,
  type: 'Note',
  data: id,
  eager: false,
  requestId: 'req_$id',
  traceId: 'trace_$id',
  endpoint: 'Write',
  recordedAt: DateTime.now().toUtc(),
);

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
    await jobStore.enqueue(QueuedJob(jobId: 'job_1', name: _job.name, input: 'a', enqueuedAt: now, dueAt: now));
    await until(() => ran.isNotEmpty);
    expect(ran, ['a']);
    expect(await host.stop(), isTrue);
    expect(host.workers!.running, isFalse);
    expect('$err', isEmpty);
  });

  test('with jobs off, the host runs the relay, and stop stops it', () async {
    final host = CadenceHost<String, String>(build, relay: _fast, out: out, err: err);
    expect((await host.start()).isPass, isTrue);
    expect('$out', contains('Outbox relay: batch 50, idle 5 ms'));
    expect(host.workers, isNull);
    await outbox.append([_envelope('b')]);
    await until(() => delivered.isNotEmpty);
    expect(delivered, ['b']);
    expect(await host.stop(), isTrue);
    expect(host.relayWorker!.running, isFalse);
  });

  test('stop waits for the open requests, so a signal does not cut them', () async {
    final host = CadenceHost<String, String>(build, out: out, err: err);
    final gate = Completer<void>();
    Future<frog.Response> slow(frog.RequestContext context) async {
      await gate.future;
      return frog.Response(statusCode: 204);
    }

    final server = await host.run(slow.use(host.provider), .loopbackIPv4, 0, stopOnSignals: false);
    addTearDown(() => server.close(force: true));
    final answer = statusOf(server);
    await until(() => host.openRequests == 1);
    var stopped = false;
    final stopping = host.stop().then((done) {
      stopped = true;
      return done;
    });
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(stopped, isFalse);
    gate.complete();
    expect(await stopping, isTrue);
    expect(await answer, 204);
    expect(host.openRequests, 0);
  });

  test('stop gives false if a request does not finish in the time', () async {
    final host = CadenceHost<String, String>(build, out: out, err: err);
    final gate = Completer<void>();
    Future<frog.Response> slow(frog.RequestContext context) async {
      await gate.future;
      return frog.Response(statusCode: 204);
    }

    final server = await host.run(slow.use(host.provider), .loopbackIPv4, 0, stopOnSignals: false);
    addTearDown(() => server.close(force: true));
    final answer = statusOf(server);
    await until(() => host.openRequests == 1);
    expect(await host.stop(timeout: const Duration(milliseconds: 50)), isFalse);
    gate.complete();
    expect(await answer, 204);
  });

  test('stop waits for the after-response work', () async {
    final host = CadenceHost<String, String>(build, out: out, err: err);
    expect((await host.start()).isPass, isTrue);
    expect((host.workers, host.relayWorker), (null, null));
    final gate = Completer<void>();
    var finished = false;
    host.afterResponse.schedule(() async {
      await gate.future;
      finished = true;
    });
    final stopping = host.stop();
    gate.complete();
    expect(await stopping, isTrue);
    expect(finished, isTrue);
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
