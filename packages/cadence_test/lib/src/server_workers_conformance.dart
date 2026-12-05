/// The groups of the job workers and the outbox relay in the conformance suite of the servers.
library;

import 'dart:async';

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:matcher/expect.dart';
import 'package:test_api/scaffolding.dart' show group, test;

import 'fake_job_store.dart';
import 'fake_outbox_store.dart';
import 'fake_unit_of_work.dart';
import 'server_under_test.dart';

/// Adds the group of the job workers for the servers that [underTest] makes.
void runJobWorkersGroup(ServerUnderTest Function() underTest) => group('job workers', () {
  test('with jobs, the server runs the workers, and stop stops them', () async {
    final out = StringBuffer();
    final options = ServerStart(out: out, jobs: true);
    final (server, _) = await startedForTest(underTest, _jobsApp(relayJob: true), options: options);
    expect('$out', contains('Jobs: standard (1), cadence.outbox (1)'));
    expect(server.jobs!.running, isTrue);
    expect(await server.running.stop(), isTrue);
    expect(server.jobs!.running, isFalse);
  });
  test('without jobs, the server runs no workers', () async {
    final out = StringBuffer();
    final (server, _) = await startedForTest(underTest, _jobsApp(), options: ServerStart(out: out));
    expect(server.jobs, isNull);
    expect('$out', isNot(contains('Jobs:')));
  });
});

/// Adds the group of the outbox relay for the servers that [underTest] makes.
void runRelayWorkerGroup(ServerUnderTest Function() underTest) => group('relay worker', () {
  _relayStops(underTest);
  _relayRestart(underTest);
  _relayNoOutbox(underTest);
  _relayJob(underTest);
  _noRelay(underTest);
});

void _relayStops(ServerUnderTest Function() underTest) =>
    test('the server runs the relay, and stop stops it', () async {
      final (outbox, notes, out) = (FakeOutboxStore(), _Notes(), StringBuffer());
      final options = ServerStart(out: out, relay: _fast);
      final (server, _) = await startedForTest(underTest, _relayApp(outbox, notes), options: options);
      expect(server.relay!.running, isTrue);
      expect('$out', contains('Outbox relay: batch 50, idle 5 ms'));
      await outbox.append([_envelope('a')]);
      await _until(() => notes.delivered.isNotEmpty);
      expect(await server.running.stop(), isTrue);
      expect(server.relay!.running, isFalse);
      expect('$out', contains('Outbox relay: RelayReport(claimed: 1, delivered: 1, failed: 0, dead: 0)'));
    });

void _relayRestart(ServerUnderTest Function() underTest) =>
    test('an entry of a server that stopped mid-delivery is delivered after a restart', () async {
      final (outbox, notes) = (FakeOutboxStore(), _Notes());
      final held = _relayApp(outbox, notes, hold: Completer<void>().future);
      final (first, _) = await startedForTest(underTest, held, options: ServerStart(relay: _fast));
      await outbox.append([_envelope('a')]);
      await _until(() => notes.started.isNotEmpty);
      // Stop the server and do not wait. The delivery did not finish, so the entry keeps its lease.
      await first.close();
      // The test expects one item. If the count is different, `single` fails the test.
      // ignore: avoid-unsafe-collection-methods
      expect(outbox.records.single.status, FakeOutboxStatus.claimed);
      final (second, _) = await startedForTest(underTest, _relayApp(outbox, notes), options: ServerStart(relay: _fast));
      await _until(() => notes.delivered.isNotEmpty);
      expect(notes.delivered, ['a 2'], reason: 'the second relay claims the entry after the lease');
      // The test expects one item. If the count is different, `single` fails the test.
      // ignore: avoid-unsafe-collection-methods
      expect(outbox.records.single.status, FakeOutboxStatus.delivered);
      expect(await second.running.stop(), isTrue);
    });

void _relayNoOutbox(ServerUnderTest Function() underTest) =>
    test('an app with no outbox gives a Fail, and the port does not open', () async {
      final err = StringBuffer();
      final options = ServerStart(err: err, relay: _fast);
      final (_, started) = await startForTest(underTest, _appWithoutOutbox(), options: options);
      expect(started.issuesOrNull!.map((issue) => issue.at.pointer), ['/settings/effects.outbox']);
      expect('$err', contains('The outbox relay did not start. Issues: 1.'));
    });

void _relayJob(ServerUnderTest Function() underTest) =>
    test('if the jobs run the built-in relay job, the server runs no second relay', () async {
      final out = StringBuffer();
      final app = _jobsApp(outbox: FakeOutboxStore(), notes: _Notes(), relayJob: true);
      final options = ServerStart(out: out, jobs: true, relay: _fast);
      final (server, _) = await startedForTest(underTest, app, options: options);
      expect(server.relay, isNull);
      expect('$out', contains('Outbox relay: the job cadence.outbox_relay'));
    });

void _noRelay(ServerUnderTest Function() underTest) => test('with no relay option, the server runs no relay', () async {
  final (server, _) = await startedForTest(underTest, _relayApp(FakeOutboxStore(), _Notes()));
  expect(server.relay, isNull);
});

/// The options of a relay that polls often and gives a short lease.
const _fast = RelayOptions(idle: Duration(milliseconds: 5), lease: Duration(milliseconds: 300));

Object? _same(String value) => value;

const _text = Contract<String>(name: 'Note', schema: TextRule(), toData: _same);

/// The notes that the outbox handler started and delivered. A delivered note has its attempt.
final class _Notes {
  final started = <String>[];
  final delivered = <String>[];

  /// The effects of the app. If you give [hold], each delivery waits for it.
  EffectRegistry<Object?> registry({Future<void>? hold}) => .new([
    EffectRoute.outbox<String, Object?>(
      _text,
      handle: (note, ctx, _) async {
        started.add(note);
        await hold;
        delivered.add('$note ${ctx.attempt}');
        return Checked.ok;
      },
    ),
  ]);
}

/// The handler of each job. It does nothing.
final class _NoteJob extends JobHandler<String> {
  const _NoteJob();

  @override
  Future<Checked<JobOutcome>> run(String job, JobContext ctx) async => const Pass(JobOutcome.done());
}

JobHandler<String> _noteJob(Object? _) => const _NoteJob();

const _standard = Job<String, Object?>(name: 'Standard', incoming: _text, create: _noteJob);

/// An app with the job `Standard`. If you give [outbox], the app delivers the [notes] through it.
///
/// If [relayJob] is `true`, the jobs of the app also deliver the outbox.
App<Object?, Object?> _jobsApp({FakeOutboxStore? outbox, _Notes? notes, bool relayJob = false}) => App.build(
  routes: const [],
  root: null,
  work: FakeUnitOfWork<Object?>(),
  effects: EffectHandling(
    // The right side of `??` cannot infer the type of the registry.
    // ignore: avoid-inferrable-type-arguments
    registry: notes?.registry() ?? const EffectRegistry<Object?>.none(),
    outbox: (_) => outbox ?? FakeOutboxStore(),
    relay: relayJob ? const RelayJobOptions() : null,
  ),
  jobs: Jobs(registry: JobRegistry([_standard]), store: (_) => FakeJobStore()),
).valueOrNull!;

/// An app with an outbox that delivers the [notes]. If you give [hold], each delivery waits for it.
App<Object?, Object?> _relayApp(FakeOutboxStore outbox, _Notes notes, {Future<void>? hold}) => App.build(
  routes: const [],
  root: null,
  work: FakeUnitOfWork<Object?>(),
  effects: EffectHandling(
    registry: notes.registry(hold: hold),
    outbox: (_) => outbox,
  ),
).valueOrNull!;

/// An app with no outbox.
App<Object?, Object?> _appWithoutOutbox() => App.build(
  routes: const [],
  root: null,
  work: FakeUnitOfWork<Object?>(),
  effects: const EffectHandling<Object?>(),
).valueOrNull!;

EffectEnvelope _envelope(String id) => .new(
  effectId: EffectId(id),
  type: 'Note',
  data: id,
  eager: false,
  requestId: RequestId('req_$id'),
  traceId: 'trace_$id',
  endpoint: 'Write',
  recordedAt: DateTime.now().toUtc(),
);

/// Waits until [done] gives `true`, for two seconds at most.
Future<void> _until(bool Function() done) async {
  for (var i = 0; i < 200 && !done(); i++) {
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
  expect(done(), isTrue);
}
