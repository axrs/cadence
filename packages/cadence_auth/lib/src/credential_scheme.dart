/// Reads the scheme and the credential of an `Authorization` header.
library;

/// Gives the credential after the [scheme] in the `Authorization` header [value], or `null` if the scheme is
/// different.
///
/// The [scheme] is in lowercase, for example `bearer`. The name of the scheme in [value] ignores the case (RFC 9110,
/// section 11.1). If [value] has the scheme and no credential, gives an empty text. The work is linear in the length
/// of [value], so a long value with many spaces does not block the isolate.
String? credentialOf(String scheme, String value) {
  final text = value.trim();
  if (text.length < scheme.length || text.substring(0, scheme.length).toLowerCase() != scheme) return null;
  final rest = text.substring(scheme.length);
  if (rest.isEmpty) return '';
  // A space or a tab must separate the scheme and the credential. Thus `bearerX` is a different scheme.
  if (rest.substring(0, 1).trim().isNotEmpty) return null;
  return rest.trim();
}
