/// The check for a dot segment in the path of a request.
library;

/// The separators in a segment of a path. A backslash and an encoded slash are separators for some file systems and
/// some servers. Thus the check splits a segment on each of them too.
final _separators = RegExp(r'\\|%5c|%2f', caseSensitive: false);

/// An encoded dot.
final _encodedDot = RegExp('%2e', caseSensitive: false);

/// A piece that has only dots, after the decode of each encoded dot.
final _onlyDots = RegExp(r'^\.+$');

/// Whether the [path] has a dot segment: a segment that has only dots, for example `.`, `..` or `...`.
///
/// The [path] is the path of a request in its encoded form, for example `/files/%2e%2e/admin`. The check:
///
/// 1. Splits the path on each `/`.
/// 2. Splits each segment on each backslash, `%5C` and `%2F`.
/// 3. Decodes each `%2e` and `%2E` to a dot.
/// 4. Finds a piece that has only dots.
///
/// A segment with dots and other characters, for example `a..b`, `file.txt` or `.well-known`, is not a dot segment.
/// This function does not decode a value two times, so `%252e` is not a dot. This function does not throw.
bool hasDotSegment(String path) {
  for (final segment in path.split('/')) {
    if (!segment.contains('.') && !segment.contains('%')) continue;
    for (final piece in segment.split(_separators)) {
      if (_onlyDots.hasMatch(piece.replaceAll(_encodedDot, '.'))) return true;
    }
  }
  return false;
}
