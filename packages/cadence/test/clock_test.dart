import 'package:cadence/cadence.dart';
import 'package:test/test.dart';

final class FixedClock implements Clock {
  FixedClock(this.time);
  DateTime time;

  @override
  DateTime now() => time;
}

void main() {
  test('the system clock gives the current time in UTC', () {
    final before = DateTime.now();
    final now = const Clock.system().now();
    expect(now.isUtc, isTrue);
    expect(now.isBefore(before), isFalse);
    expect(now.difference(DateTime.now()).abs(), lessThan(const Duration(seconds: 1)));
  });

  test('a ULID generator gives a different id for each call', () {
    const ids = IdGenerator.ulid();
    final made = List.generate(100, (_) => ids.next()).toSet();
    expect(made, hasLength(100));
    expect(made, everyElement(matches(RegExp(r'^[0-9A-HJKMNP-TV-Z]{26}$'))));
  });

  test('a ULID generator encodes the time of its clock, so the ids sort by time', () {
    final clock = FixedClock(DateTime.utc(2026, 12, 6));
    final ids = IdGenerator.ulid(clock: clock);
    final first = ids.next();
    clock.time = clock.time.add(const Duration(milliseconds: 1));
    final second = ids.next();
    expect(first.substring(0, 10), isNot(second.substring(0, 10)));
    expect(first.compareTo(second), lessThan(0));
    expect(
      IdGenerator.ulid(clock: FixedClock(DateTime.utc(2026, 12, 6))).next().substring(0, 10),
      first.substring(0, 10),
    );
  });
}
