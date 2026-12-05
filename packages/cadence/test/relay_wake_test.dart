import 'dart:async';

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:test/test.dart';

/// An event that goes through the outbox.
final class Pinged {
  const Pinged(this.id);
  final String id;

  static const contract = Contract<Pinged>(name: 'Pinged', schema: ObjectRule(_read), toData: _toData);

  static Checked<Pinged> _read(ObjectReader f) {
    final id = f.required('id', const TextRule(minLength: 1));
    return f.build(() => Pinged(id.value));
  }

  static Object? _toData(Pinged e) => {'id': e.id};
}

void main() {
  late MkClock clock;
  late FakeOutboxStore outbox;
  late List<String> delivered;
  late StreamController<void> wake;
  late OutboxRelay<String, String> relay;

  setUp(() {
    clock = MkClock(DateTime.utc(2026, 12, 13, 10));
    outbox = FakeOutboxStore(clock: clock);
    delivered = [];
    wake = StreamController<void>.broadcast();
    relay = OutboxRelay<String, String>(
      root: 'deps',
      work: FakeUnitOfWork<String>(),
      outbox: (_) => outbox,
      effects: EffectRegistry<String>([
        EffectRoute.outbox<Pinged, String>(
          Pinged.contract,
          handle: (event, ctx, deps) async {
            delivered.add(event.id);
            return Checked.ok;
          },
        ),
      ]),
      clock: clock,
    );
  });
  tearDown(() => wake.close());

  Future<void> append(String id) => outbox.append([
    EffectEnvelope(
      effectId: EffectId(id),
      type: 'Pinged',
      data: {'id': id},
      eager: false,
      requestId: RequestId('req_$id'),
      endpoint: 'Ping',
      recordedAt: clock.now(),
    ),
  ]);

  /// Waits until [delivered] has [count] entries, for one second at most.
  Future<void> deliveredCount(int count) async {
    for (var i = 0; i < 100 && delivered.length < count; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
  }

  test('an event of wake ends the wait of idle, and the relay delivers the entry at once', () async {
    final worker = RelayWorker(relay, idle: const Duration(hours: 1), wake: wake.stream)..start();
    addTearDown(worker.stop);
    await Future<void>.delayed(const Duration(milliseconds: 50));
    await append('a');
    wake.add(null);
    await deliveredCount(1);
    expect(delivered, ['a']);

    await append('b');
    wake.add(null);
    await deliveredCount(2);
    expect(delivered, ['a', 'b']);
  });

  test('with no event of wake, the relay waits for idle', () async {
    final worker = RelayWorker(relay, idle: const Duration(hours: 1), wake: wake.stream)..start();
    addTearDown(worker.stop);
    await Future<void>.delayed(const Duration(milliseconds: 50));
    await append('a');
    await Future<void>.delayed(const Duration(milliseconds: 200));
    expect(delivered, isEmpty);
    expect(await worker.stop(timeout: const Duration(seconds: 1)), isTrue, reason: 'stop ends the wait');
  });

  test('an error of wake does not stop the relay', () async {
    final worker = RelayWorker(relay, idle: const Duration(milliseconds: 20), wake: wake.stream)..start();
    addTearDown(worker.stop);
    wake.addError(StateError('the connection closed'));
    await append('a');
    await deliveredCount(1);
    expect(delivered, ['a']);
  });

  test('RelayOptions keeps the wake signal', () {
    expect(RelayOptions(wake: wake.stream).wake, isNotNull);
    expect(const RelayOptions().wake, isNull);
  });
}
