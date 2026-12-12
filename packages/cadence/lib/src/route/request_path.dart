/// The path of a request, split into its segments and decoded one time.
library;

/// The encoded path of a request, split at each `/` and decoded one time, for example `/products/prd_1`.
///
/// The route table makes one [RequestPath] for each request, and gives it to each `PathTemplate` that it tries. Thus
/// the cost of the split and of the decode does not increase with the number of routes.
final class RequestPath {
  const RequestPath._(this.segments);

  /// Splits and decodes [path], the encoded path of a request. This method does not throw.
  ///
  /// If [path] does not start with `/`, returns `null`. No template matches such a path. The path `/` has no
  /// segments.
  static RequestPath? tryParse(String path) {
    if (!path.startsWith('/')) return null;
    final texts = path == '/' ? const <String>[] : path.substring(1).split('/');
    return RequestPath._(List.unmodifiable(texts.map(_decode)));
  }

  /// The decoded segments, in their sequence.
  ///
  /// A segment is `null` if one of its escapes does not decode. No template matches a path with such a segment.
  final List<String?> segments;

  /// Decodes the escapes of [segment], or gives `null` if an escape does not decode. A segment with no escape is
  /// not changed, so a path with unicode characters that are not escaped also matches.
  static String? _decode(String segment) {
    if (!segment.contains('%')) return segment;
    try {
      return Uri.decodeComponent(segment);
    } on ArgumentError {
      return null;
    } on FormatException {
      return null;
    }
  }
}
