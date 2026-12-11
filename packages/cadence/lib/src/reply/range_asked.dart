part of 'byte_ranges.dart';

/// The ranges that a request asks for.
sealed class RangeAsked {
  const RangeAsked();

  /// The maximum number of ranges in one `Range` header. A longer list gives [WholeBody].
  static const maxRanges = 16;

  /// The maximum number of ranges that overlap a range before them, or that start before the range before them in
  /// the header. More such ranges give [WholeBody], because a client does not need them (RFC 9110, section 14.2).
  static const maxIrregular = 2;

  /// Gives the ranges of the `Range` header [text] for a body of [size] bytes.
  ///
  /// The result is one of these:
  ///
  /// - [WholeBody] for no header, a header that is not correct, or a list that is too long or too irregular. The
  ///   server must ignore a header that is not correct.
  /// - [RangeNotInBody] if no range of the list is in the body.
  /// - [OneRange] if the ranges in the body give one range after the merge.
  /// - [ManyRanges] for two or more ranges.
  ///
  /// The function ignores a range that starts after the body. It merges the ranges that overlap or touch, and
  /// sorts the ranges by their start.
  static RangeAsked parse(int size, String? text) {
    final specs = _specsOf(text);
    if (specs == null || specs.isEmpty || specs.length > maxRanges) return const WholeBody();
    final ranges = <ByteRange>[];
    for (final spec in specs) {
      final (:valid, :range) = _rangeOf(size, spec);
      if (!valid) return const WholeBody();
      if (range != null) ranges.add(range);
    }
    if (ranges.isEmpty) return const RangeNotInBody();
    if (_irregular(ranges) > maxIrregular) return const WholeBody();
    return switch (_merge(ranges)) {
      [final one] => OneRange(one),
      final merged => ManyRanges(merged),
    };
  }

  // #docregion guard
  /// Gives the specs of the ranges of the header [text], with no empty spec. Gives `null` if the header is not a
  /// header of `bytes`.
  static List<String>? _specsOf(String? text) {
    if (text == null) return null;
    final equals = text.indexOf('=');
    if (equals < 0 || text.substring(0, equals).trim().toLowerCase() != 'bytes') return null;
    return [
      for (final spec in text.substring(equals + 1).split(','))
        if (spec.trim().isNotEmpty) spec.trim(),
    ];
  }
  // #enddocregion guard

  /// Gives the range of one [spec] for a body of [size] bytes.
  ///
  /// A spec that is not correct is not `valid`. A correct spec that is not in the body gives no `range`.
  static ({bool valid, ByteRange? range}) _rangeOf(int size, String spec) {
    const invalid = (valid: false, range: null);
    final match = _spec.firstMatch(spec);
    if (match == null) return invalid;
    final (first, last) = (match[1]!, match[2]!);
    if (first.isEmpty) return last.isEmpty ? invalid : (valid: true, range: _suffix(size, _number(last)));
    final start = _number(first);
    if (last.isNotEmpty && _number(last) < start) return invalid;
    if (start >= size) return (valid: true, range: null);
    return (valid: true, range: ByteRange(start, last.isEmpty ? size - 1 : min(_number(last), size - 1)));
  }

  /// Gives the last [length] bytes of a body of [size] bytes, or `null` if the range is empty.
  static ByteRange? _suffix(int size, int length) =>
      length > 0 && size > 0 ? ByteRange(length >= size ? 0 : size - length, size - 1) : null;

  /// Counts the [ranges] that start before the range before them, or that overlap a range before them.
  static int _irregular(List<ByteRange> ranges) => [
    for (var i = 1; i < ranges.length; i++)
      // The loop keeps the index in the range of the list.
      // ignore: avoid-unsafe-collection-methods
      if (ranges[i].start < ranges[i - 1].start || ranges.take(i).any((before) => _overlap(before, ranges[i]))) i,
  ].length;

  static final _spec = RegExp(r'^(\d*)\s*-\s*(\d*)$');

  /// A number with more digits than this is larger than each body.
  static const _maxDigits = 15;

  /// Gives the value of the [digits]. A number that is too large gives a value larger than each body.
  static int _number(String digits) => digits.length > _maxDigits ? 1 << 52 : int.parse(digits);

  static bool _overlap(ByteRange a, ByteRange b) => a.start <= b.end && b.start <= a.end;

  /// Sorts the [ranges] by their start, and merges the ranges that overlap or touch.
  static List<ByteRange> _merge(List<ByteRange> ranges) {
    final sorted = [...ranges]..sort((a, b) => a.start.compareTo(b.start));
    // The caller gives one range or more, so the list is not empty.
    // ignore: avoid-unsafe-collection-methods
    final merged = [sorted.first];
    for (final range in sorted.skip(1)) {
      // The list starts with one range, so it is not empty.
      // ignore: avoid-unsafe-collection-methods
      final last = merged.last;
      if (range.start <= last.end + 1) {
        // The list starts with one range, so it is not empty.
        // ignore: avoid-unsafe-collection-methods
        merged.last = ByteRange(last.start, max(last.end, range.end));
      } else {
        merged.add(range);
      }
    }
    return merged;
  }
}

// #docregion sealed
/// No range: the response has the whole body.
final class WholeBody extends RangeAsked {
  /// Makes the answer.
  const WholeBody();
}

/// One range of the body: the response is a `206` with `Content-Range`.
final class OneRange extends RangeAsked {
  /// Makes the answer for the [range].
  const OneRange(this.range);

  /// The range, inside the body.
  final ByteRange range;
}

/// Two or more ranges of the body: the response is a `206` with `multipart/byteranges`.
final class ManyRanges extends RangeAsked {
  /// Makes the answer for the [ranges].
  const ManyRanges(this.ranges);

  /// The ranges, inside the body. They are sorted by their start, and they do not overlap or touch.
  final List<ByteRange> ranges;
}

/// A range that is not in the body: the response is a `416`.
final class RangeNotInBody extends RangeAsked {
  /// Makes the answer.
  const RangeNotInBody();
}
// #enddocregion sealed
