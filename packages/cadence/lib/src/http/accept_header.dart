/// The `Accept` header of a request.
library;

import 'media_type.dart';

/// One media range of `Accept`, with its quality [q].
final class MediaRange {
  /// Makes the range [type] with the quality [q].
  const MediaRange(this.type, {this.q = 1});

  /// The media range, for example `application/*`. The parameters do not include `q`.
  final MediaType type;

  /// The quality, from 0 to 1. A quality of 0 means "not acceptable".
  final double q;

  /// How specific the range is: 0 for `*/*`, 1 for `type/*`, and 2 for `type/subtype`.
  int get specificity => type.type == '*' ? 0 : (type.subtype == '*' ? 1 : 2);

  /// Whether this range includes [media]. The parameters are not compared.
  bool includes(MediaType media) =>
      specificity == 0 || (type.type == media.type && (specificity == 1 || type.subtype == media.subtype));

  @override
  String toString() => q == 1 ? '$type' : '$type; q=$q';
}

/// The media ranges of an `Accept` header, in the order of the header.
final class AcceptHeader {
  const AcceptHeader._(this.text, this.ranges);

  /// The header for a request with no `Accept`: it accepts each media type.
  static const any = AcceptHeader._('*/*', [MediaRange(MediaType('*', '*'))]);

  /// Parses the value of an `Accept` header.
  ///
  /// If [header] is `null` or empty, the result is [any]. A range that does not parse is ignored. A quality that does
  /// not parse is 1. If no range parses, the result accepts nothing. This method does not throw.
  static AcceptHeader parse(String? header) {
    if (header == null || header.trim().isEmpty) return any;
    final ranges = [
      for (final part in header.split(','))
        if (MediaType.tryParse(part) case final type?) _rangeOf(type),
    ];
    return AcceptHeader._(header, List.unmodifiable(ranges));
  }

  /// Gives the range of the media [type], with the quality of its `q` parameter. The range has no `q` parameter.
  static MediaRange _rangeOf(MediaType type) {
    final q = double.tryParse(type.parameters['q'] ?? '1') ?? 1;
    return MediaRange(
      MediaType(type.type, type.subtype, parameters: Map.of(type.parameters)..remove('q')),
      q: q.clamp(0, 1).toDouble(),
    );
  }

  /// The text of the header.
  final String text;

  /// The media ranges, in the order of the header.
  final List<MediaRange> ranges;

  /// The quality of [media], and the specificity of the range that gives it.
  ///
  /// The most specific range that includes [media] gives the quality. If no range includes [media], the quality
  /// is 0.
  (double, int) qualityOf(MediaType media) {
    MediaRange? best;
    for (final range in ranges) {
      if (range.includes(media) && (best == null || range.specificity > best.specificity)) best = range;
    }
    return best == null ? (0, -1) : (best.q, best.specificity);
  }

  @override
  String toString() => text;
}
