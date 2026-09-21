import 'package:cadence/cadence.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:test/test.dart';

void main() {
  group('MkClock', () {
    test('gives the same time until advance', () {
      final clock = MkClock(DateTime.utc(2026, 12, 6));
      expect(clock.now(), DateTime.utc(2026, 12, 6));
      expect(clock.now(), DateTime.utc(2026, 12, 6));
      clock.advance(const Duration(minutes: 15));
      expect(clock.now(), DateTime.utc(2026, 12, 6, 0, 15));
    });

    test('a negative duration fails the test', () {
      final clock = MkClock(DateTime.utc(2026, 12, 6));
      expect(() => clock.advance(const Duration(seconds: -1)), throwsA(isA<TestFailure>()));
      expect(clock.now(), DateTime.utc(2026, 12, 6));
    });

    test('gives the time of a ULID generator', () {
      final clock = MkClock(DateTime.utc(2026, 12, 6));
      final ids = IdGenerator.ulid(clock: clock);
      expect(ids.next().substring(0, 10), IdGenerator.ulid(clock: clock).next().substring(0, 10));
    });
  });

  group('MkIds', () {
    test('gives the ids in their sequence', () {
      final ids = MkIds(['prd_1', 'prd_2']);
      expect(ids.unused, 2);
      expect([ids.next(), ids.next()], ['prd_1', 'prd_2']);
      expect((ids.given, ids.unused), (2, 0));
    });

    test('fails the test if no id is left', () {
      final ids = MkIds(['prd_1'])..next();
      expect(ids.next, throwsA(isA<TestFailure>().having((f) => f.message, 'message', contains('gave all 1 ids'))));
    });

    test('does not change when the list of the test changes', () {
      final list = ['prd_1'];
      final ids = MkIds(list);
      list[0] = 'prd_9';
      expect(ids.next(), 'prd_1');
    });
  });
}
