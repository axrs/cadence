/// The date format of HTTP headers, for example `Last-Modified`.
library;

const _days = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
const _months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];

/// Gives [time] in the HTTP date format of RFC 9110 (IMF-fixdate), for example `Sun, 06 Nov 1994 08:49:37 GMT`.
///
/// The format has no fractions of a second, thus the text drops them. The text is in UTC.
String formatHttpDate(DateTime time) {
  final utc = time.toUtc();
  String two(int value) => value.toString().padLeft(2, '0');
  return '${_days[utc.weekday - 1]}, ${two(utc.day)} ${_months[utc.month - 1]} ${utc.year.toString().padLeft(4, '0')} '
      '${two(utc.hour)}:${two(utc.minute)}:${two(utc.second)} GMT';
}
