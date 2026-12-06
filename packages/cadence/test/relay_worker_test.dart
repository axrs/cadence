import 'dart:async';

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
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

EffectEnvelope envelope(String id) => EffectEnvelope(
  effectId: EffectId(id),
  type: 'Note',
  data: id,
  eager: false,
  requestId: RequestId('req_$id'),
  traceId: 'trace_$id',
  endpoint: 'Write',
  recordedAt: DateTime.now().toUtc(),
);

Checked<App<String, String>> build(OutboxStore outbox, {bool withOutbox = true}) => App.build(
  routes: const [],
  root: 'deps',
  work: FakeUnitOfWork<String>(),
  effects: EffectHandling(
    registry: withOutbox ? effects : const EffectRegistry.none(),
    outbox: withOutbox ? (_) => outbox : null,
  ),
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

  group('RelayWorker', () {
    late List<RelayReport> batches;
    late RelayWorker<String, String> worker;
    setUp(() {
      batches = <RelayReport>[];
      worker = RelayWorker(
        OutboxRelay.of(build(outbox).valueOrNull!).valueOrNull!,
        idle: const Duration(milliseconds: 5),
        onBatch: (result) => batches.add(result.valueOrNull!),
      );
    });

    test('starts one time only', () async {
      expect(worker.running, isFalse);
      expect((worker.start(), worker.start(), worker.running), (true, false, true));
      await worker.stop();
    });

    test('runs the relay until stop', () async {
      worker.start();
      await outbox.append([envelope('a')]);
      await until(() => delivered.isNotEmpty);
      expect(await worker.stop(), isTrue);
      expect(delivered, ['a 1']);
      expect(batches.where((report) => report.claimed > 0).single.delivered, 1);
    });

    test('does not start again after stop', () async {
      worker.start();
      await worker.stop();
      expect((worker.running, worker.start()), (false, false));
    });
  });

  test('stop gives false if the batch does not finish in the time', () async {
    gate = Completer<void>();
    final worker = RelayWorker(OutboxRelay.of(build(outbox).valueOrNull!).valueOrNull!)..start();
    await outbox.append([envelope('a')]);
    await until(() => started.isNotEmpty);
    expect(await worker.stop(timeout: const Duration(milliseconds: 20)), isFalse);
    gate!.complete();
  });
}
