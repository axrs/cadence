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

  /// The media types that the purpose accepts.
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
  bool accepts(String contentType) {
    final type = contentType.split(';').first.trim().toLowerCase();
    final family = type.split('/').first;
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
