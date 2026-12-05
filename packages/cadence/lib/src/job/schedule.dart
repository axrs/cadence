/// The schedules of scheduled jobs: cron expressions, fixed intervals and times of the day, in a time zone.
library;

import 'package:cadence_contract/cadence_contract.dart';
import 'package:timezone/data/latest_all.dart' as tz_data;
import 'package:timezone/timezone.dart' as tz;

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

const _cronFormat = Format.pattern('cron expression');
const _timeFormat = Format.pattern('time of day');
const _zoneFormat = Format.pattern('time zone');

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

/// The slots of a schedule in a time zone: the days that agree with [matches], at each of the [times] of the day.
final class _Calendar {
  _Calendar(this.location, this.matches, this.times);

  final tz.Location location;
  final bool Function(DateTime day) matches;

  /// The hours and minutes of the day, in sequence.
  final List<(int, int)> times;

  static const _day = Duration(days: 1);
  static const _maxDays = 5 * 366;

  List<DateTime> slots(DateTime after, DateTime until, int limit) {
    final found = <DateTime>{};
    final first = _localDay(after).subtract(_day);
    var day = _localDay(until).add(_day);
    // A slot can move past midnight at a change of the clock. Thus, read one more day after the limit.
    var extra = 1;
    for (var count = 0; count < _maxDays && !day.isBefore(first); count++, day = day.subtract(_day)) {
      if (found.length >= limit && extra-- <= 0) break;
      for (final slot in _slotsOf(day)) {
        if (slot.isAfter(after) && !slot.isAfter(until)) found.add(slot);
      }
    }
    return (found.toList()..sort((a, b) => b.compareTo(a))).take(limit).toList();
  }

  DateTime? next(DateTime after) {
    var day = _localDay(after).subtract(_day);
    DateTime? best;
    for (var count = 0; count < _maxDays; count++, day = day.add(_day)) {
      for (final slot in _slotsOf(day)) {
        if (slot.isAfter(after) && (best == null || slot.isBefore(best))) best = slot;
      }
      // Read one more day after the first slot, for a slot that moved past midnight.
      if (best != null && day.isAfter(_localDay(best))) return best;
    }
    return best;
  }

  /// The date of [instant] on the clock of the zone, as a UTC date at midnight.
  DateTime _localDay(DateTime instant) {
    final ms = instant.millisecondsSinceEpoch;
    final local = DateTime.fromMillisecondsSinceEpoch(ms + _offset(ms), isUtc: true);
    return DateTime.utc(local.year, local.month, local.day);
  }

  Iterable<DateTime> _slotsOf(DateTime day) sync* {
    if (!matches(day)) return;
    for (final (hour, minute) in times) {
      yield _resolve(DateTime.utc(day.year, day.month, day.day, hour, minute));
    }
  }

  int _offset(int ms) => location.timeZone(ms).offset.inMilliseconds;

  /// Gives the instant of the time [wall] on the clock of the zone.
  ///
  /// If the time occurs two times, gives the first. If the time does not occur, gives the instant with the offset
  /// before the change, which is the same distance after the change.
  DateTime _resolve(DateTime wall) {
    final ms = wall.millisecondsSinceEpoch;
    const day = 86400000;
    final offsets = {_offset(ms - day), _offset(ms), _offset(ms + day)};
    final valid = [
      for (final offset in offsets)
        if (_offset(ms - offset) == offset) ms - offset,
    ];
    final instants = valid.isEmpty ? [for (final offset in offsets) ms - offset] : valid;
    instants.sort();
    // The set of offsets is never empty, so the list of instants is not empty.
    // ignore: avoid-unsafe-collection-methods
    return DateTime.fromMillisecondsSinceEpoch(valid.isEmpty ? instants.last : instants.first, isUtc: true);
  }
}

/// A parsed cron expression.
final class _Cron {
  _Cron._(this.problems, this._fields);

  static final _cache = <String, _Cron>{};

  /// The number of fields of a cron expression.
  static const _fieldCount = 5;

  /// The index of the field of the day of the month.
  static const _dayOfMonth = 2;

  /// The index of the field of the month. A month starts at 1, not 0.
  static const _month = 3;

  /// The index of the field of the day of the week.
  static const _dayOfWeek = 4;

  static const _macros = {
    '@yearly': '0 0 1 1 *',
    '@annually': '0 0 1 1 *',
    '@monthly': '0 0 1 * *',
    '@weekly': '0 0 * * 0',
    '@daily': '0 0 * * *',
    '@midnight': '0 0 * * *',
    '@hourly': '0 * * * *',
  };

  static const _months = ['JAN', 'FEB', 'MAR', 'APR', 'MAY', 'JUN', 'JUL', 'AUG', 'SEP', 'OCT', 'NOV', 'DEC'];
  static const _weekdays = ['SUN', 'MON', 'TUE', 'WED', 'THU', 'FRI', 'SAT'];

  static const _specs = <_Spec>[
    ('minute', 0, 59, <String>[]),
    ('hour', 0, 23, <String>[]),
    ('day of the month', 1, 31, <String>[]),
    ('month', 1, 12, _months),
    ('day of the week', 0, 7, _weekdays),
  ];

  final List<String> problems;
  final List<_Field> _fields;

  static _Cron parse(String expression) => _cache.putIfAbsent(expression, () => _parse(expression));

  static _Cron _parse(String expression) {
    final text = _macros[expression.trim().toLowerCase()] ?? expression.trim();
    final parts = text.split(RegExp(r'\s+'));
    if (parts.length != _fieldCount) {
      return _Cron._([
        'the cron expression "$expression" has ${parts.length} fields. Give five fields: the minute, the hour, the '
            'day of the month, the month and the day of the week.',
      ], const []);
    }
    final (problems, fields) = _fieldsOf(expression, parts);
    if (problems.isEmpty) problems.addAll(_neverProblems(expression, fields));
    return _Cron._(problems, fields);
  }

  /// Parses the five [parts] of the [expression]. Gives a problem for each part that is not correct.
  static (List<String>, List<_Field>) _fieldsOf(String expression, List<String> parts) {
    final problems = <String>[];
    final fields = <_Field>[];
    for (final (i, spec) in _specs.indexed) {
      // The check above keeps the index in the range of the list.
      // ignore: avoid-unsafe-collection-methods
      final text = parts[i];
      switch (_Field.parse(text, spec, offset: i == _month ? 1 : 0)) {
        case final field?:
          fields.add(field);
        case null:
          final (name, min, max, _) = spec;
          problems.add(
            'the $name field "$text" of the cron expression "$expression" is not correct. Give a value from $min to '
            '$max.',
          );
      }
    }
    return (problems, fields);
  }

  /// The largest day of each month, from January. February has 29 days in a leap year.
  static const _monthDays = [31, 29, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31];

  /// Gives a problem if no month of the [fields] has a day of the month of the [fields], for example `0 0 31 2 *`.
  ///
  /// The check applies only if the day of the week is `*`. Else a day of the week can match.
  static List<String> _neverProblems(String expression, List<_Field> fields) {
    // A cron expression always has five fields, so the index is always in the range.
    // ignore: avoid-unsafe-collection-methods
    final (dom, month, dow) = (fields[_dayOfMonth], fields[_month], fields[_dayOfWeek]);
    if (dom.star || !dow.star) return const [];
    // A month is 1 to 12, so the index is always in the range.
    // ignore: avoid-unsafe-collection-methods
    final possible = month.values.any((m) => dom.values.any((day) => day <= _monthDays[m - 1]));
    if (possible) return const [];
    return ['no month of the cron expression "$expression" has its day of the month, so the job never runs.'];
  }

  List<(int, int)> get times => [
    // A cron expression always has five fields, so the index is always in the range.
    // ignore: avoid-unsafe-collection-methods
    for (final hour in _fields[1].values.toList()..sort())
      // A cron expression always has five fields, so the index is always in the range.
      // ignore: avoid-unsafe-collection-methods
      for (final minute in _fields[0].values.toList()..sort()) (hour, minute),
  ];

  bool matches(DateTime day) {
    // A cron expression always has five fields, so the index is always in the range.
    // ignore: avoid-unsafe-collection-methods
    final (dom, month, dow) = (_fields[_dayOfMonth], _fields[_month], _fields[_dayOfWeek]);
    if (!month.values.contains(day.month)) return false;
    final weekday = day.weekday % 7;
    final inDom = dom.values.contains(day.day);
    final inDow = dow.values.contains(weekday) || (weekday == 0 && dow.values.contains(7));
    if (!dom.star && !dow.star) return inDom || inDow;
    return inDom && inDow;
  }
}

/// The name, the lowest value, the highest value and the value names of one field of a cron expression.
typedef _Spec = (String name, int min, int max, List<String> names);

/// One field of a cron expression: its values, and whether it starts with `*`.
final class _Field {
  const _Field(this.values, {required this.star});

  final Set<int> values;
  final bool star;

  static final _item = RegExp(r'^(\*|([0-9A-Za-z]+)(?:-([0-9A-Za-z]+))?)(?:/(\d+))?$');

  /// Parses [text], or gives `null` if it is not correct. A name has the value of its index and [offset].
  static _Field? parse(String text, _Spec spec, {required int offset}) {
    final values = <int>{};
    for (final item in text.split(',')) {
      final match = _item.firstMatch(item);
      final range = match == null ? null : _rangeOf(match, spec, offset: offset);
      if (range == null) return null;
      final (from, to, step) = range;
      values.addAll([for (var v = from; v <= to; v += step) v]);
    }
    return _Field(values, star: text.startsWith('*'));
  }

  /// Gives the first value, the last value and the step of one item [match] of a field, or `null`.
  ///
  /// A step is from 1 to the size of the range of the field. A larger step does not fit in an `int`, or makes the
  /// loop of [parse] overflow.
  static (int, int, int)? _rangeOf(RegExpMatch match, _Spec spec, {required int offset}) {
    final (_, min, max, _) = spec;
    final step = switch (match[4]) {
      null => 1,
      final text => int.tryParse(text),
    };
    if (step == null || step < 1 || step > max - min + 1) return null;
    if (match[1] == '*') return (min, max, step);
    final start = _valueOf(match[2], spec, offset: offset);
    if (start == null) return null;
    final end = match[3] == null ? (match[4] == null ? start : max) : _valueOf(match[3], spec, offset: offset);
    if (end == null || end < start) return null;
    return (start, end, step);
  }

  /// Gives the value of the [token], or `null`. A name has the value of its index and [offset].
  static int? _valueOf(String? token, _Spec spec, {required int offset}) {
    if (token == null) return null;
    final (_, min, max, names) = spec;
    final index = names.indexOf(token.toUpperCase());
    final number = index >= 0 ? index + offset : int.tryParse(token);
    return number != null && number >= min && number <= max ? number : null;
  }
}
