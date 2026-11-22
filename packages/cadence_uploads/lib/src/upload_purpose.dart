/// The purposes of uploads.
library;

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';

/// Checks if the caller of a request can ask for a ticket. A `Fail` stops the request with its issues.
typedef UploadCheck = Checked<void> Function(RequestContext ctx);

/// What an upload can be for. A purpose stops, for example, a video of 2 GB as a product image.
final class UploadPurpose {
  /// Makes the purpose.
  ///
  /// A type of [types] can end with `/*`, for example `image/*`. If [types] is empty, no upload is accepted.
  const UploadPurpose({
    required this.types,
    required this.maxBytes,
    this.who,
    this.ttl = const Duration(hours: 24),
    this.hold = false,
  });

  /// The media types that the purpose accepts, for example `image/png` or `image/*`.
  ///
  /// A family such as `image/*` does not accept `image/svg+xml`. An SVG file can contain a script. Thus, if the
  /// purpose accepts SVG, give `image/svg+xml` in [types]. cadence does not compare the type with the bytes.
  final Set<String> types;

  /// The largest upload in bytes.
  final int maxBytes;

  /// Checks the caller, or `null` if each authenticated caller can ask for a ticket.
  final UploadCheck? who;

  /// The time after which an upload that is not claimed expires.
  final Duration ttl;

  /// If `true`, a complete upload stays pending until the app calls `Uploads.accept` or `Uploads.reject`.
  ///
  /// Use it to check the content on your own servers, for example for malware. cadence has no scanner.
  final bool hold;

  /// Whether the purpose accepts the media type [contentType]. The parameters of the type do not count.
  ///
  /// If [contentType] is not one media type, the result is `false`. See [mediaTypeOf].
  bool accepts(String contentType) {
    final type = mediaTypeOf(contentType);
    if (type == null) return false;
    final family = type.split('/').first;
    // An SVG file can contain a script, so only its own name accepts it.
    if (type == 'image/svg+xml') return types.contains(type);
    return types.any((allowed) => allowed == type || allowed == '$family/*');
  }
}

/// The purposes of an app by name, for example `product-image`.
final class UploadPurposes {
  /// Makes the purposes.
  const UploadPurposes(this.byName);

  /// The purposes by name.
  final Map<String, UploadPurpose> byName;

  /// The purpose with the [name], or `null`.
  UploadPurpose? operator [](String name) => byName[name];
}

/// The form of one media type: a token, `/`, a token, and parameters with a token name and a token value.
final _mediaType = RegExp(
  r"^([!#$%&'*+.^_`|~0-9A-Za-z-]+)/([!#$%&'*+.^_`|~0-9A-Za-z-]+)"
  r"(?:[ \t]*;[ \t]*[!#$%&'*+.^_`|~0-9A-Za-z-]+=[!#$%&'*+.^_`|~0-9A-Za-z-]+)*[ \t]*$",
);

/// Gives the type and the subtype of the media type [text] in lower case, for example `image/png`, or `null`.
///
/// The text must be one media type, with optional parameters. A parameter value must be a token. If the text has a
/// comma, a quote, a control character or another character that a token does not allow, the result is `null`.
/// For example, `image/x,text/html` is a list of two types. A browser uses the last type of a list, so the upload
/// could become an HTML page.
///
/// The result has no parameters. Store and sign only the result.
String? mediaTypeOf(String text) => switch (_mediaType.firstMatch(text.trim())) {
  final match? => '${match.group(1)!.toLowerCase()}/${match.group(2)!.toLowerCase()}',
  null => null,
};
