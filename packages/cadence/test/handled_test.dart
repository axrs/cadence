import 'package:cadence/cadence.dart';
import 'package:test/test.dart';

final _trace = DecisionTrace(
  requestId: const RequestId('req_1'),
  startedAt: DateTime.utc(2026),
  duration: .zero,
  status: 200,
  terminalNode: .isServiceAvailable,
  steps: const [],
);

Handled _streamed() => Handled(
  const RawResponse(status: 200),
  _trace,
  streamed: true,
  writeTimeout: const Duration(seconds: 3),
);

void main() {
  group('Handled', () {
    test('withEffects keeps the stream flag and the write timeout', () {
      final handled = _streamed().withEffects(const []);
      expect(handled.streamed, isTrue);
      expect(handled.writeTimeout, const Duration(seconds: 3));
    });

    test('withHeader keeps the stream flag', () {
      expect(_streamed().withHeader('X-Test', 'yes').streamed, isTrue);
    });

    test('withWriteTimeout keeps the stream flag', () {
      expect(_streamed().withWriteTimeout(null).streamed, isTrue);
    });

    test('the stream flag is false by default', () {
      expect(Handled(const RawResponse(status: 200), _trace).withEffects(const []).streamed, isFalse);
    });
  });
}
