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

    // 5 December 2026 is a Saturday.
    test('a range of names of days gives the weekdays', () {
      expect(const Schedule.cron('0 9 * * MON-FRI').slots(utc(12, 5), utc(12, 8, 23), limit: 10), [
        utc(12, 8, 9),
        utc(12, 7, 9),
      ]);
    });

    test('a step gives each multiple of the step', () {
      expect(const Schedule.cron('*/15 10 * * *').slots(utc(12, 8, 10), utc(12, 8, 11), limit: 10), [
        utc(12, 8, 10, 45),
        utc(12, 8, 10, 30),
        utc(12, 8, 10, 15),
      ]);
    });

    for (final (expression, from, next) in [
      ('0 8,20 * dec 0,7', utc(12, 8), utc(12, 13, 8)),
      ('@daily', utc(12, 8, 10), utc(12, 9)),
      ('5-10/5 0 1 1 *', utc(12, 8), DateTime.utc(2027, 1, 1, 0, 5)),
    ]) {
      test('the next slot of $expression after $from is $next', () {
        expect(Schedule.cron(expression).next(from), next);
      });
    }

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

    // A step that is too large for an `int`, or larger than the range of the field, is an issue, not an exception.
    for (final (expression, zone, problems) in [
      ('0 3 * *', null, ['cadence.invalid_format']),
      ('*/99999999999999999999 * * * *', null, ['cadence.invalid_format']),
      ('59/9223372036854775807 * * * *', null, ['cadence.invalid_format']),
      ('*/61 * * * *', null, ['cadence.invalid_format']),
      ('*/59 * * * *', null, <String>[]),
      ('61 24 0 13 8', null, List.filled(5, 'cadence.invalid_format')),
      ('*/0 5-1 * * *', null, List.filled(2, 'cadence.invalid_format')),
      ('0 3 * * *', 'Mars/Base', ['cadence.invalid_format']),
    ]) {
      test('the expression $expression in the zone $zone has the problems $problems', () {
        final schedule = Schedule.cron(expression, zone: zone ?? 'UTC');
        expect(schedule.problems().map((problem) => problem.$1.code), problems);
      });
    }

    test('a wrong expression has no next slot', () {
      expect(const Schedule.cron('0 3 * *').next(utc(12, 8)), isNull);
    });

    test('a wrong zone has no slots, and its problem names the zone', () {
      const schedule = Schedule.cron('0 3 * * *', zone: 'Mars/Base');
      expect(schedule.slots(utc(1, 1), utc(12, 8), limit: 1), isEmpty);
      expect(schedule.problems().single.$2, contains('Mars/Base'));
    });

    test('a day of the month that no month of the expression has is a problem', () {
      final (kind, reason) = const Schedule.cron('0 0 31 2 *').problems().single;
      expect(kind.code, 'cadence.invalid_format');
      expect(reason, contains('never runs'));
    });

    test('a day of the month that no month of the expression has has no next slot', () {
      expect(const Schedule.cron('0 0 30 2 *').next(utc(12, 8)), isNull);
    });

    for (final (expression, count) in [
      ('0 0 31 4,6 *', 1),
      ('0 0 29 2 *', 0),
      ('0 0 31 2 1', 0),
      ('0 0 30,31 2,3 *', 0),
    ]) {
      test('the days of the month of $expression have $count problems', () {
        expect(Schedule.cron(expression).problems(), hasLength(count));
      });
    }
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
