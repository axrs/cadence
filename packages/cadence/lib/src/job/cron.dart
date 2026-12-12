part of 'schedule.dart';

const _cronFormat = Format.pattern('cron expression');
const _timeFormat = Format.pattern('time of day');
const _zoneFormat = Format.pattern('time zone');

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
      switch (_Field.tryParse(text, spec, offset: i == _month ? 1 : 0)) {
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
  static _Field? tryParse(String text, _Spec spec, {required int offset}) {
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
  /// loop of [tryParse] overflow.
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
