/// The date format of HTTP headers, for example `Last-Modified`.
///
/// Use these functions in place of `HttpDate` of `dart:io`. They operate on each runtime, also without `dart:io`.
library;

const _days = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
const _months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];

/// Gives [time] in the HTTP date format of RFC 9110 (IMF-fixdate), for example `Sun, 06 Nov 1994 08:49:37 GMT`.
///
/// The format has no fractions of a second, thus the text drops them. The text is in UTC.
String formatHttpDate(DateTime time) {
  final utc = time.toUtc();
  String two(int value) => value.toString().padLeft(2, '0');
  // A weekday is 1 to 7 and a month is 1 to 12, so the index is always in the range.
  // ignore: avoid-unsafe-collection-methods
  return '${_days[utc.weekday - 1]}, ${two(utc.day)} ${_months[utc.month - 1]} ${utc.year.toString().padLeft(4, '0')} '
      '${two(utc.hour)}:${two(utc.minute)}:${two(utc.second)} GMT';
}

/// Parses an HTTP date, or gives `null` if [text] is not one.
///
/// RFC 9110 tells a recipient to accept three formats:
///
/// - IMF-fixdate: `Sun, 06 Nov 1994 08:49:37 GMT`.
/// - RFC 850: `Sunday, 06-Nov-94 08:49:37 GMT`. A two-digit year that is more than 50 years in the future of
///   [now] is in the past century.
/// - asctime: `Sun Nov  6 08:49:37 1994`.
///
/// The name of the day is not checked. The result is in UTC.
DateTime? tryParseHttpDate(String text, {DateTime? now}) {
  final value = text.trim();
  if (_imf.firstMatch(value) case final m?) return _date(year: m[3]!, month: m[2]!, day: m[1]!, time: _time(m, 4));
  if (_rfc850.firstMatch(value) case final m?) {
    final year = int.parse(m[3]!);
    final thisYear = (now ?? DateTime.now()).toUtc().year;
    var full = thisYear - thisYear % _century + year;
    if (full > thisYear + _maxYearsAhead) full -= _century;
    return _date(year: '$full', month: m[2]!, day: m[1]!, time: _time(m, 4));
  }
  if (_asctime.firstMatch(value) case final m?) return _date(year: m[6]!, month: m[1]!, day: m[2]!, time: _time(m, 3));
  return null;
}

/// The number of years in a century.
const _century = 100;

/// A two-digit year of RFC 850 is at most this number of years in the future (RFC 9110, section 5.6.7).
const _maxYearsAhead = 50;

final _imf = RegExp(r'^[A-Z][a-z]{2}, (\d{2}) ([A-Z][a-z]{2}) (\d{4}) (\d{2}):(\d{2}):(\d{2}) GMT$');
final _rfc850 = RegExp(r'^[A-Z][a-z]+, (\d{2})-([A-Z][a-z]{2})-(\d{2}) (\d{2}):(\d{2}):(\d{2}) GMT$');
final _asctime = RegExp(r'^[A-Z][a-z]{2} ([A-Z][a-z]{2}) ([ \d]\d) (\d{2}):(\d{2}):(\d{2}) (\d{4})$');

/// Gives the hour, the minute and the second of the match [m], from the group [first].
(String, String, String) _time(RegExpMatch m, int first) => (m[first]!, m[first + 1]!, m[first + 2]!);

/// Gives the date of the texts of a match, or `null` if the date is not valid. The [time] has the hour, the minute
/// and the second.
DateTime? _date({
  required String year,
  required String month,
  required String day,
  required (String, String, String) time,
}) {
  final (hour, minute, second) = time;
  final m = _months.indexOf(month) + 1;
  final values = [
    for (final part in [year, day.trim(), hour, minute, second]) int.parse(part),
  ];
  // The list has a fixed length, so the index is always in the range.
  // ignore: avoid-unsafe-collection-methods
  if (m == 0 || values[1] < 1 || values[1] > 31 || values[2] > 23 || values[3] > 59 || values[4] > 60) return null;
  // ignore: avoid-unsafe-collection-methods
  final date = DateTime.utc(values[0], m, values[1], values[2], values[3], values[4]);
  // A day that the month does not have, for example 31 Feb, moves to the next month. Such a date is not valid.
  return date.month == m ? date : null;
}
