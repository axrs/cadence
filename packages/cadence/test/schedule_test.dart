import 'package:cadence/cadence.dart';
import 'package:test/test.dart';

DateTime utc(int month, int day, [int hour = 0, int minute = 0]) => DateTime.utc(2026, month, day, hour, minute);

void main() {
  group('cron', () {
    test('a daily time in a zone with no daylight saving time', () {
      const schedule = Schedule.cron('0 3 * * *', zone: 'Australia/Brisbane');
      expect(schedule.problems(), isEmpty);
      // 03:00 in Brisbane is 17:00 UTC on the day before.
      expect(schedule.next(utc(12, 8)), utc(12, 8, 17));
      expect(schedule.slots(utc(12, 5), utc(12, 8), limit: 10), [utc(12, 7, 17), utc(12, 6, 17), utc(12, 5, 17)]);
    });

    test('a time that the clock skips runs at the same distance after the change', () {
      // On 4 October 2026, Sydney goes from 02:00 (+10:00) to 03:00 (+11:00). Thus 02:30 becomes 03:30.
      const schedule = Schedule.cron('30 2 * * *', zone: 'Australia/Sydney');
      expect(schedule.next(utc(10, 3, 12)), utc(10, 3, 16, 30));
      expect(schedule.next(utc(10, 3, 16, 30)), utc(10, 4, 15, 30));
    });

    test('a time that occurs two times runs one time, at the first', () {
      // On 5 April 2026, Sydney goes from 03:00 (+11:00) back to 02:00 (+10:00).
      const schedule = Schedule.cron('30 2 * * *', zone: 'Australia/Sydney');
      expect(schedule.slots(utc(4, 4, 12), utc(4, 5), limit: 10), [utc(4, 4, 15, 30)]);
      expect(schedule.next(utc(4, 4, 15, 30)), utc(4, 5, 16, 30));
    });

    test('ranges, names, steps and lists', () {
      // 5 December 2026 is a Saturday.
      expect(const Schedule.cron('0 9 * * MON-FRI').slots(utc(12, 5), utc(12, 8, 23), limit: 10), [
        utc(12, 8, 9),
        utc(12, 7, 9),
      ]);
      expect(const Schedule.cron('*/15 10 * * *').slots(utc(12, 8, 10), utc(12, 8, 11), limit: 10), [
        utc(12, 8, 10, 45),
        utc(12, 8, 10, 30),
        utc(12, 8, 10, 15),
      ]);
      expect(const Schedule.cron('0 8,20 * dec 0,7').next(utc(12, 8)), utc(12, 13, 8));
      expect(const Schedule.cron('@daily').next(utc(12, 8, 10)), utc(12, 9));
      expect(const Schedule.cron('5-10/5 0 1 1 *').next(utc(12, 8)), DateTime.utc(2027, 1, 1, 0, 5));
    });

    test('a day of the month and a day of the week: a day that agrees with one is correct', () {
      const schedule = Schedule.cron('0 0 1 * MON');
      expect(schedule.slots(utc(11, 30), utc(12, 14), limit: 10), [utc(12, 14), utc(12, 7), utc(12, 1)]);
    });

    test('the limit keeps the latest slots', () {
      expect(const Schedule.cron('0 * * * *').slots(utc(12, 8), utc(12, 8, 10), limit: 2), [
        utc(12, 8, 10),
        utc(12, 8, 9),
      ]);
    });

    test('a wrong expression or zone has problems, and no slots', () {
      List<String> codes(Schedule schedule) => [for (final (kind, _) in schedule.problems()) kind.code];
      expect(codes(const Schedule.cron('0 3 * *')), ['cadence.invalid_format']);
      // A step that is too large for an `int`, or larger than the range of the field, is an issue, not an exception.
      expect(codes(const Schedule.cron('*/99999999999999999999 * * * *')), ['cadence.invalid_format']);
      expect(codes(const Schedule.cron('59/9223372036854775807 * * * *')), ['cadence.invalid_format']);
      expect(codes(const Schedule.cron('*/61 * * * *')), ['cadence.invalid_format']);
      expect(codes(const Schedule.cron('*/59 * * * *')), isEmpty);
      expect(codes(const Schedule.cron('61 24 0 13 8')), hasLength(5));
      expect(codes(const Schedule.cron('*/0 5-1 * * *')), hasLength(2));
      expect(codes(const Schedule.cron('0 3 * * *', zone: 'Mars/Base')), ['cadence.invalid_format']);
      expect(const Schedule.cron('0 3 * *').next(utc(12, 8)), isNull);
      expect(const Schedule.cron('0 3 * * *', zone: 'Mars/Base').slots(utc(1, 1), utc(12, 8), limit: 1), isEmpty);
      final (_, reason) = const Schedule.cron('0 3 * * *', zone: 'Mars/Base').problems().single;
      expect(reason, contains('Mars/Base'));
    });

    test('a day of the month that no month of the expression has is a problem, and has no next slot', () {
      expect(const Schedule.cron('0 0 30 2 *').next(utc(12, 8)), isNull);
      final (kind, reason) = const Schedule.cron('0 0 31 2 *').problems().single;
      expect(kind.code, 'cadence.invalid_format');
      expect(reason, contains('never runs'));
      expect(const Schedule.cron('0 0 31 4,6 *').problems(), hasLength(1));
      expect(const Schedule.cron('0 0 29 2 *').problems(), isEmpty);
      expect(const Schedule.cron('0 0 31 2 1').problems(), isEmpty);
      expect(const Schedule.cron('0 0 30,31 2,3 *').problems(), isEmpty);
    });
  });

  group('every', () {
    test('the slots are multiples of the interval', () {
      const schedule = Schedule.every(Duration(minutes: 5));
      expect(schedule.slots(utc(12, 8, 10, 2), utc(12, 8, 10, 20), limit: 10), [
        utc(12, 8, 10, 20),
        utc(12, 8, 10, 15),
        utc(12, 8, 10, 10),
        utc(12, 8, 10, 5),
      ]);
      expect(schedule.next(utc(12, 8, 10, 20)), utc(12, 8, 10, 25));
      expect('$schedule', 'Schedule.every(0:05:00.000000)');
    });

    test('an interval less than one second is a problem', () {
      const schedule = Schedule.every(Duration(milliseconds: 10));
      expect(schedule.problems().single.$1.code, 'cadence.too_small');
      expect(schedule.slots(utc(12, 8), utc(12, 9), limit: 1), isEmpty);
      expect(schedule.next(utc(12, 8)), isNull);
    });
  });

  group('at', () {
    test('the times of each day, in a zone', () {
      // Berlin is at +01:00 in December.
      const schedule = Schedule.at(['17:30', '09:00'], zone: 'Europe/Berlin');
      expect(schedule.next(utc(12, 8, 9)), utc(12, 8, 16, 30));
      expect(schedule.slots(utc(12, 8), utc(12, 9), limit: 10), [utc(12, 8, 16, 30), utc(12, 8, 8)]);
    });

    test('a wrong time, or no time, is a problem', () {
      expect(const Schedule.at(['9:00', '24:00']).problems(), hasLength(2));
      expect(const Schedule.at([]).problems().single.$1.code, 'cadence.required');
      expect(const Schedule.at(['9:00']).next(utc(12, 8)), isNull);
    });
  });

  test('schedules with the same values are equal', () {
    expect(const Schedule.cron('0 3 * * *'), const Schedule.cron('0 3 * * *', zone: 'UTC'));
    expect(Schedule.at(['09:00'].toList()), const Schedule.at(['09:00']));
    expect(const Schedule.every(Duration(minutes: 1)), const Schedule.every(Duration(seconds: 60)));
  });
}
