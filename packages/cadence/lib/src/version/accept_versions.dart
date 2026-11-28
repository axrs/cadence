/// The versions that the media type sources read from a parsed `Accept` header.
///
/// The package does not export this library. The engine parses `Accept` one time for each request, and gives the
/// parsed header to these functions.
library;

import '../http/accept_header.dart';
import '../http/raw_request.dart';
import 'version_policy.dart';

/// Gives the value of the first media range in [accept] that has the parameter [param], or `null`.
///
/// The name of the parameter is not case sensitive.
String? paramVersionIn(String param, AcceptHeader accept) {
  final name = param.toLowerCase();
  for (final range in accept.ranges) {
    for (final MapEntry(:key, :value) in range.type.parameters.entries) {
      if (key.toLowerCase() == name) return value;
    }
  }
  return null;
}

/// Gives the version of the first media range in [accept] with the subtype `vnd.<vendor>.v<version>`, or `null`.
String? vendorVersionIn(String vendor, AcceptHeader accept) {
  final prefix = 'vnd.${vendor.toLowerCase()}.v';
  for (final range in accept.ranges) {
    final subtype = range.type.subtype.toLowerCase();
    if (!subtype.startsWith(prefix)) continue;
    final plus = subtype.indexOf('+', prefix.length);
    final version = plus < 0 ? subtype.substring(prefix.length) : subtype.substring(prefix.length, plus);
    if (version.isNotEmpty) return version;
  }
  return null;
}

/// Reads the text of the version from the [request] with the [source].
///
/// A media type source reads the parsed [accept], and does not parse the `Accept` header of the [request] again. The
/// result is the same as the result of `VersionSource.read`.
String? readVersion(VersionSource source, AcceptHeader accept, RawRequest request) => switch (source) {
  MediaTypeParamVersion(:final param) => paramVersionIn(param, accept),
  VendorMediaTypeVersion(:final vendor) => vendorVersionIn(vendor, accept),
  PathVersion() || HeaderVersion() || QueryVersion() => source.read(request),
};
