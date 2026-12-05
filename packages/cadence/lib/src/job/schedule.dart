/// The schedules of scheduled jobs: cron expressions, fixed intervals and times of the day, in a time zone.
library;

import 'package:cadence_contract/cadence_contract.dart';
import 'package:timezone/data/latest_all.dart' as tz_data;
import 'package:timezone/timezone.dart' as tz;

part 'cron.dart';
part 'schedule_calendar.dart';

/// When a scheduled job runs. Each time is a slot.
///
/// ```dart
/// Schedule.cron('0 3 * * *', zone: 'Australia/Brisbane')   // each day at 03:00 in Brisbane
/// Schedule.every(const Duration(minutes: 5))              // at 00:00, 00:05, 00:10 … UTC
/// Schedule.at(['09:00', '17:30'], zone: 'Europe/Berlin')  // each day at 09:00 and 17:30 in Berlin
/// ```
///
/// A schedule in a time zone uses the clock of the zone, so it follows the changes of daylight saving time:
///
/// - The clock can go forward, so a time of the schedule does not occur on a day. Then the slot is at the first
///   time after the change. For example, 02:30 becomes 03:30.
/// - If a time occurs two times on a day, because the clock goes back, the slot is at the first of the two times.
sealed class Schedule {
  const Schedule();

  /// A schedule from a cron expression with five fields, in the time zone [zone].
  ///
  /// The fields are the minute (0–59), the hour (0–23), the day of the month (1–31) and the month (1–12 or
  /// `JAN`–`DEC`). The last field is the day of the week (0–7 or `SUN`–`SAT`, where 0 and 7 are Sunday). A field can be `*`, a number, a range
  /// `a-b`, a step `*/n` or `a-b/n`, or a list of these with commas. The names `@yearly`, `@monthly`, `@weekly`,
  /// `@daily` and `@hourly` are also correct.
  ///
  /// The day of the month and the day of the week can both be other than `*`. Then a day that agrees with one of
  /// them is correct. Other cron programs do the same.
  const factory Schedule.cron(String expression, {String zone}) = CronSchedule;

  /// A slot at each multiple of [interval] from 1970-01-01T00:00:00Z.
  const factory Schedule.every(Duration interval) = EverySchedule;

  /// A slot each day at each of the [times], in the form `HH:mm`, in the time zone [zone].
  const factory Schedule.at(List<String> times, {String zone}) = AtSchedule;

  /// Gives the problems of the schedule, for the startup checks of `App.build`. Each problem has its kind and its
  /// reason. A schedule with problems has no slots.
  Iterable<(IssueKind, String)> problems();

  /// Gives a maximum of [limit] slots that are after [after] and not after [until], the latest slot first.
  ///
  /// The slots are in UTC.
  List<DateTime> slots(DateTime after, DateTime until, {required int limit});

  /// Gives the first slot after [after], in UTC. If there is no slot in the next five years, gives `null`.
  DateTime? next(DateTime after);

  /// The text of the schedule, for a log. Each subclass gives it.
  @override
  // The declaration tells DCM that each subclass gives a text. It is not a new implementation.
  // ignore: avoid-unnecessary-overrides
  String toString();
}

/// A schedule from a cron expression. See [Schedule.cron].
final class CronSchedule extends Schedule {
  /// Makes the schedule.
  const CronSchedule(this.expression, {this.zone = 'UTC'});

  /// The cron expression.
  final String expression;

  /// The name of the time zone in the IANA database, for example `Australia/Brisbane`.
  final String zone;

  @override
  Iterable<(IssueKind, String)> problems() => [
    ..._Cron.parse(expression).problems.map((reason) => (const InvalidFormat(_cronFormat), reason)),
    ?_zoneProblem(zone),
  ];

  @override
  List<DateTime> slots(DateTime after, DateTime until, {required int limit}) =>
      _calendar?.slots(after, until, limit) ?? const [];

  @override
  DateTime? next(DateTime after) => _calendar?.next(after);

  _Calendar? get _calendar {
    final cron = _Cron.parse(expression);
    final location = _location(zone);
    if (cron.problems.isNotEmpty || location == null) return null;
    return _Calendar(location, cron.matches, cron.times);
  }

  @override
  bool operator ==(Object other) => other is CronSchedule && other.expression == expression && other.zone == zone;

  @override
  int get hashCode => Object.hash(expression, zone);

  @override
  String toString() => 'Schedule.cron($expression, $zone)';
}

/// A schedule with a fixed interval. See [Schedule.every].
final class EverySchedule extends Schedule {
  /// Makes the schedule.
  const EverySchedule(this.interval);

  /// The time between two slots.
  final Duration interval;

  @override
  Iterable<(IssueKind, String)> problems() => [
    if (interval < const Duration(seconds: 1))
      (
        const TooSmall(Bound(measure: .value, limit: 1)),
        'the interval $interval is less than one second. Give one second or more.',
      ),
  ];

  @override
  List<DateTime> slots(DateTime after, DateTime until, {required int limit}) {
    if (problems().isNotEmpty) return const [];
    final step = interval.inMicroseconds;
    final from = after.microsecondsSinceEpoch;
    var slot = until.microsecondsSinceEpoch ~/ step * step;
    final found = <DateTime>[];
    while (found.length < limit && slot > from) {
      found.add(DateTime.fromMicrosecondsSinceEpoch(slot, isUtc: true));
      slot -= step;
    }
    return found;
  }

  @override
  DateTime? next(DateTime after) {
    if (problems().isNotEmpty) return null;
    final step = interval.inMicroseconds;
    return DateTime.fromMicrosecondsSinceEpoch((after.microsecondsSinceEpoch ~/ step + 1) * step, isUtc: true);
  }

  @override
  bool operator ==(Object other) => other is EverySchedule && other.interval == interval;

  @override
  int get hashCode => interval.hashCode;

  @override
  String toString() => 'Schedule.every($interval)';
}

/// A schedule at times of the day. See [Schedule.at].
final class AtSchedule extends Schedule {
  /// Makes the schedule.
  const AtSchedule(this.times, {this.zone = 'UTC'});

  /// The times of the day, in the form `HH:mm`.
  final List<String> times;

  /// The name of the time zone in the IANA database.
  final String zone;

  static final _time = RegExp(r'^([01]\d|2[0-3]):([0-5]\d)$');

  @override
  Iterable<(IssueKind, String)> problems() => [
    if (times.isEmpty) (const Required(), 'the schedule has no times. Give one or more times in the form HH:mm.'),
    for (final time in times)
      if (!_time.hasMatch(time))
        (const InvalidFormat(_timeFormat), 'the time "$time" is not in the form HH:mm, for example 09:30.'),
    ?_zoneProblem(zone),
  ];

  @override
  List<DateTime> slots(DateTime after, DateTime until, {required int limit}) =>
      _calendar?.slots(after, until, limit) ?? const [];

  @override
  DateTime? next(DateTime after) => _calendar?.next(after);

  _Calendar? get _calendar {
    final location = _location(zone);
    if (location == null || problems().isNotEmpty) return null;
    final parsed = {
      for (final time in times)
        if (_time.firstMatch(time) case final match?) (int.parse(match[1]!), int.parse(match[2]!)),
    }.toList()..sort((a, b) => a.$1 != b.$1 ? a.$1 - b.$1 : a.$2 - b.$2);
    return _Calendar(location, (_) => true, parsed);
  }

  @override
  bool operator ==(Object other) =>
      other is AtSchedule && other.zone == zone && other.times.join(',') == times.join(',');

  @override
  int get hashCode => Object.hash(Object.hashAll(times), zone);

  @override
  String toString() => 'Schedule.at(${times.join(', ')}, $zone)';
}

/// What the scheduler does with a slot while the run of the last slot is not finished.
enum Overlap {
  /// Do not run the new slot. The store records it as cancelled.
  skip,

  /// Wait. The scheduler enqueues the slot after the last run is finished, if the catch-up rule keeps it.
  queue,

  /// Run the new slot at the same time as the last run.
  allow,
}

/// What the scheduler does with the slots that it missed, for example while no instance of the app ran.
///
/// A slot is missed if it is older than the grace time of the scheduler.
enum CatchUp {
  /// Run no missed slot. Run only the slots in the grace time.
  none,

  /// Run one time, for the latest slot.
  latestOnly,

  /// Run each missed slot, to a maximum of `maxCatchUp` slots. The scheduler keeps the latest slots.
  ///
  /// The overlap rule also applies between the missed slots. With `Overlap.skip`, only the oldest slot runs. With
  /// `Overlap.queue`, the slots run one after the other.
  all,
}

/// Loads the time zone database one time. The database is in the package, so this does no I/O.
final bool _loaded = () {
  try {
    tz_data.initializeTimeZones();
    return true;
  } on Object {
    return false;
  }
}();

tz.Location? _location(String zone) {
  if (zone == 'UTC') return tz.UTC;
  if (!_loaded) return null;
  try {
    return tz.getLocation(zone);
  } on Object {
    return null;
  }
}

(IssueKind, String)? _zoneProblem(String zone) => _location(zone) == null
    ? (
        const InvalidFormat(_zoneFormat),
        'the time zone "$zone" is not in the IANA database. Give a name such as Australia/Brisbane or UTC.',
      )
    : null;
