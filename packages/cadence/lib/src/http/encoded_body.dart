/// The encoded bytes of a body.
library;

/// The encoded data of a body: the bytes, and the headers that describe them.
///
/// The data is a list of [bytes] or a [stream] of bytes. This class has the same members and semantics as the
/// `EncodedBody` of treble.
final class EncodedBody {
  /// Makes data from [bytes] with an optional [contentType] and an optional [contentEncoding]. See
  /// [fixesMediaType].
  const EncodedBody.bytes(List<int> this.bytes, {this.contentType, this.contentEncoding, this.fixesMediaType = false})
    : stream = null,
      _length = null;

  /// Makes data from [stream] with an optional [contentType], an optional [contentEncoding] and an optional
  /// [length] in bytes. See [fixesMediaType].
  const EncodedBody.stream(
    Stream<List<int>> this.stream, {
    this.contentType,
    this.contentEncoding,
    this.fixesMediaType = false,
    int? length,
  }) : bytes = null,
       _length = length;

  /// The data without bytes.
  static const empty = EncodedBody.bytes(<int>[]);

  /// The bytes, or `null` if the data is a [stream].
  final List<int>? bytes;

  /// The source of the bytes, or `null` if the data is a list of [bytes].
  final Stream<List<int>>? stream;

  /// The value of the `Content-Type` header, or `null`.
  final String? contentType;

  /// Whether the bytes can only have the media type of [contentType].
  ///
  /// If `true`, a `Content-Type` header with a different media type does not replace [contentType]. A header with
  /// the same media type and different parameters, for example a different `charset`, replaces it.
  final bool fixesMediaType;

  /// The value of the `Content-Encoding` header, for example `gzip`, or `null`.
  final String? contentEncoding;

  final int? _length;

  /// The number of bytes, or `null` if it is not known.
  int? get length => bytes?.length ?? _length;

  /// Returns the `Content-Type` value to send, if [header] is a `Content-Type` header from a different place, or
  /// `null`.
  ///
  /// The value is [header], except in these cases:
  ///
  /// * [header] is `null`. Then the value is [contentType].
  /// * [contentType] has a `boundary` parameter. Only the body knows the correct boundary.
  /// * [fixesMediaType] is `true`, and [header] has a different media type.
  String? contentTypeFor(String? header) {
    final type = contentType;
    if (type == null || header == null) return header ?? type;
    final parts = type.split(';');
    if (parts.skip(1).any((part) => part.split('=').first.trim().toLowerCase() == 'boundary')) return type;
    if (fixesMediaType && _mediaTypeOf(header) != _mediaTypeOf(type)) return type;
    return header;
  }

  static String _mediaTypeOf(String type) => type.split(';').first.trim().toLowerCase();
}
