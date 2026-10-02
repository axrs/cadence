import 'dart:async';

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_shelf/cadence_shelf.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:test/test.dart';

Object? _same(String value) => value;

const _text = Contract<String>(name: 'Note', schema: TextRule(), toData: _same);

/// The effects that the handler delivered, with the attempt.
final delivered = <String>[];

/// If not `null`, the handler waits for this completer.
Completer<void>? gate;

/// The handler starts each delivery here, before it waits for the [gate].
final started = <String>[];

final effects = EffectRegistry<String>([
  EffectRoute.outbox<String, String>(
    _text,
    handle: (note, ctx, deps) async {
      started.add(note);
      if (gate case final gate?) await gate.future;
      delivered.add('$note ${ctx.attempt}');
      return Checked.ok;
    },
  ),
]);

final class _NoteJob extends JobHandler<String> {
  const _NoteJob();

  @override
  Future<Checked<JobOutcome>> run(String job, JobContext ctx) async => const Pass(JobOutcome.done());
}

JobHandler<String> _noteJob(String _) => const _NoteJob();

const _job = Job<String, String>(name: 'Note', incoming: _text, create: _noteJob);

EffectEnvelope envelope(String id) => EffectEnvelope(
  effectId: id,
  type: 'Note',
  data: id,
  eager: false,
  requestId: 'req_$id',
  traceId: 'trace_$id',
  endpoint: 'Write',
  recordedAt: DateTime.now().toUtc(),
);

Checked<App<String, String>> build(OutboxStore outbox, {bool withOutbox = true}) => App.build(
  routes: const [],
  root: 'deps',
  work: FakeUnitOfWork<String>(),
  effects: withOutbox ? effects : const EffectRegistry.none(),
  outbox: withOutbox ? (_) => outbox : null,
);

/// Waits until [done] is `true`, for two seconds at most.
Future<void> until(bool Function() done) async {
  for (var i = 0; i < 200 && !done(); i++) {
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
  expect(done(), isTrue);
}

const fast = RelayOptions(idle: Duration(milliseconds: 5), lease: Duration(milliseconds: 300));

void main() {
  late FakeOutboxStore outbox;

  setUp(() {
    outbox = FakeOutboxStore();
    delivered.clear();
    started.clear();
    gate = null;
  });

  test('RelayWorker runs the relay until stop', () async {
    final relay = OutboxRelay.of(build(outbox).valueOrNull!).valueOrNull!;
    final batches = <RelayReport>[];
    final worker = RelayWorker(
      relay,
      idle: const Duration(milliseconds: 5),
      onBatch: (result) => batches.add(result.valueOrNull!),
    );
    expect(worker.running, isFalse);
    expect(worker.start(), isTrue);
    expect(worker.start(), isFalse);
    expect(worker.running, isTrue);
    await outbox.append([envelope('a')]);
    await until(() => delivered.isNotEmpty);
    expect(delivered, ['a 1']);
    expect(await worker.stop(), isTrue);
    expect((worker.running, worker.start()), (false, false));
    expect(batches.where((report) => report.claimed > 0).single.delivered, 1);
  });

  test('stop gives false if the batch does not finish in the time', () async {
    gate = Completer<void>();
    final worker = RelayWorker(OutboxRelay.of(build(outbox).valueOrNull!).valueOrNull!)..start();
    await outbox.append([envelope('a')]);
    await until(() => started.isNotEmpty);
    expect(await worker.stop(timeout: const Duration(milliseconds: 20)), isFalse);
    gate!.complete();
  });

  group('startShelf(relay:)', () {
    test('the server runs the relay, and stop stops it', () async {
      final out = StringBuffer();
      final server = (await startShelf(() async => build(outbox), port: 0, relay: fast, out: out)).valueOrNull!;
      expect(server.relay!.running, isTrue);
      expect('$out', contains('Outbox relay: batch 50, idle 5 ms'));
      await outbox.append([envelope('a')]);
      await until(() => delivered.isNotEmpty);
      expect(await server.stop(), isTrue);
      expect(server.relay!.running, isFalse);
      expect('$out', contains('Outbox relay: RelayReport(claimed: 1, delivered: 1, failed: 0, dead: 0)'));
    });

    test('an entry of a server that stopped mid-delivery is delivered after a restart', () async {
      gate = Completer<void>();
      final first = (await startShelf(
        () async => build(outbox),
        port: 0,
        relay: fast,
        out: StringBuffer(),
      )).valueOrNull!;
      await outbox.append([envelope('a')]);
      await until(() => started.isNotEmpty);
      // Stop the server and do not wait. The delivery did not finish, so the entry keeps its lease.
      await first.close();
      expect(outbox.records.single.status, FakeOutboxStatus.claimed);
      gate = null;
      final second = (await startShelf(
        () async => build(outbox),
        port: 0,
        relay: fast,
        out: StringBuffer(),
      )).valueOrNull!;
      await until(() => delivered.isNotEmpty);
      expect(delivered, ['a 2'], reason: 'the second relay claims the entry after the lease');
      expect(outbox.records.single.status, FakeOutboxStatus.delivered);
      expect(await second.stop(), isTrue);
    });

    test('an app with no outbox gives a Fail, and the port does not open', () async {
      final err = StringBuffer();
      final started = await startShelf(
        () async => build(outbox, withOutbox: false),
        port: 0,
        relay: fast,
        out: StringBuffer(),
        err: err,
      );
      expect(started.issuesOrNull!.map((issue) => issue.at.pointer), ['/settings/outbox']);
      expect('$err', contains('The outbox relay did not start. Issues: 1.'));
    });

    test('if the jobs run the built-in relay job, the server runs no second relay', () async {
      final out = StringBuffer();
      final app = App.build(
        routes: const [],
        root: 'deps',
        work: FakeUnitOfWork<String>(),
        effects: effects,
        outbox: (_) => outbox,
        jobs: JobRegistry([_job]),
        jobStore: (_) => FakeJobStore(),
      );
      final server = (await startShelf(() async => app, port: 0, jobs: true, relay: fast, out: out)).valueOrNull!;
      expect(server.relay, isNull);
      expect('$out', contains('Outbox relay: the job cadence.outbox_relay'));
      await server.close();
    });

    test('with no relay option, the server runs no relay', () async {
      final server = (await startShelf(() async => build(outbox), port: 0, out: StringBuffer())).valueOrNull!;
      expect(server.relay, isNull);
      await server.close();
    });
  });
}
