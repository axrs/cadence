/// A media type, for example `application/json; charset=utf-8`.
library;

/// A media type: a [type], a [subtype] and the [parameters].
///
/// The [type], the [subtype] and the names of the parameters are in lower case. The values of the parameters keep
/// their case. A media range of `Accept` uses the same class, for example `application/*` or `*/*`.
final class MediaType {
  /// Makes the media type [type]/[subtype] with the [parameters].
  const MediaType(this.type, this.subtype, {this.parameters = const {}});

  /// `application/json`.
  static const json = MediaType('application', 'json');

  /// `application/problem+json`, from RFC 9457.
  // The subtypes are not equal. DCM does not compare them.
  // ignore: avoid-duplicate-constant-values
  static const problemJson = MediaType('application', 'problem+json');

  /// `application/x-www-form-urlencoded`.
  // The subtypes are not equal. DCM does not compare them.
  // ignore: avoid-duplicate-constant-values
  static const form = MediaType('application', 'x-www-form-urlencoded');

  /// The media type of a body with parts and files: `multipart/form-data`.
  static const multipart = MediaType('multipart', 'form-data');

  /// Parses [text], for example the value of a `Content-Type` header.
  ///
  /// If [text] is not a media type, returns `null`. A parameter with no `=` is ignored. This method does not throw.
  static MediaType? tryParse(String text) {
    final parts = text.split(';');
    final essence = parts.first.trim().toLowerCase().split('/');
    // The check above keeps the index in the range of the list.
    // ignore: avoid-unsafe-collection-methods
    if (essence.length != 2 || !_isToken(essence[0]) || !_isToken(essence[1])) return null;
    return MediaType(
      // The check above keeps the index in the range of the list.
      // ignore: avoid-unsafe-collection-methods
      essence[0],
      // ignore: avoid-unsafe-collection-methods
      essence[1],
      parameters: {
        for (final part in parts.skip(1))
          if (part.indexOf('=') case final i when i > 0)
            part.substring(0, i).trim().toLowerCase(): _unquote(part.substring(i + 1).trim()),
      },
    );
  }

  /// The type, for example `application`, or `*` in a media range.
  final String type;

  /// The subtype, for example `json`, or `*` in a media range.
  final String subtype;

  /// The parameters, for example `charset`. The names are in lower case.
  final Map<String, String> parameters;

  /// The type and the subtype with no parameters, for example `application/json`.
  String get essence => '$type/$subtype';

  /// The suffix of the [subtype] after `+`, for example `json` for `problem+json`, or `null`.
  String? get suffix {
    final i = subtype.lastIndexOf('+');
    return i < 0 ? null : subtype.substring(i + 1);
  }

  /// Two media types are equal when they have the same essence and the same parameters.
  @override
  bool operator ==(Object other) =>
      other is MediaType &&
      other.essence == essence &&
      other.parameters.length == parameters.length &&
      parameters.entries.every((entry) => other.parameters[entry.key] == entry.value);

  @override
  int get hashCode =>
      Object.hash(essence, Object.hashAllUnordered(parameters.entries.map((e) => '${e.key}=${e.value}')));

  /// The text form, for example `text/plain; charset=utf-8`.
  @override
  String toString() => [essence, for (final MapEntry(:key, :value) in parameters.entries) '$key=$value'].join('; ');

  static final _token = RegExp(r"^[a-z0-9!#$%&'*+.^_`|~-]+$");

  static bool _isToken(String text) => _token.hasMatch(text);

  static String _unquote(String value) =>
      value.length >= 2 && value.startsWith('"') && value.endsWith('"') ? value.substring(1, value.length - 1) : value;
}
