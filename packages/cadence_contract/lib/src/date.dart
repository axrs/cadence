/// A calendar date without a time.
library;

import 'checked.dart';
import 'issue.dart';
import 'issue_kind.dart';
import 'issues.dart';

/// A calendar date without a time and without a time zone, for example `2026-12-07`.
final class Date implements Comparable<Date> {
  /// Makes the date [year]-[month]-[day].
  ///
  /// Do not give a date that is not in the calendar, for example `2026-02-30`. Use [Date.parse] for text from a
  /// request, because it gives an issue for such a date.
  const Date(this.year, this.month, this.day);

  /// Returns the date of [value] in its own time zone.
  Date.of(DateTime value) : this(value.year, value.month, value.day);

  /// Parses the RFC 3339 form `YYYY-MM-DD`.
  ///
  /// If [text] does not have this form, or the date is not in the calendar, returns a [Fail] with
  /// `InvalidFormat(Format.date)`.
  static Checked<Date> parse(String text) {
    final match = _pattern.firstMatch(text);
    if (match != null) {
      final date = Date(int.parse(match[1]!), int.parse(match[2]!), int.parse(match[3]!));
      if (date.isValid) return Pass(date);
    }
    return Fail(Issues.of(Issue(const InvalidFormat(Format.date), received: Recorded(text))));
  }

  static final _pattern = RegExp(r'^(\d{4})-(\d{2})-(\d{2})$');

  /// The year.
  final int year;

  /// The month, from 1 to 12.
  final int month;

  /// The day of the month, from 1.
  final int day;

  /// Whether this date is in the calendar. For example, `2026-02-30` is not.
  bool get isValid {
    final utc = DateTime.utc(year, month, day);
    return month >= 1 && month <= 12 && utc.month == month && utc.day == day;
  }

  /// The start of this date in UTC.
  DateTime toDateTime() => DateTime.utc(year, month, day);

  @override
  int compareTo(Date other) => switch (year.compareTo(other.year)) {
    0 => switch (month.compareTo(other.month)) {
      0 => day.compareTo(other.day),
      final order => order,
    },
    final order => order,
  };

  @override
  bool operator ==(Object other) => other is Date && other.year == year && other.month == month && other.day == day;

  @override
  int get hashCode => Object.hash(year, month, day);

  /// The RFC 3339 form, for example `2026-12-07`.
  @override
  String toString() =>
      '${year.toString().padLeft(4, '0')}-${month.toString().padLeft(2, '0')}-${day.toString().padLeft(2, '0')}';
}
