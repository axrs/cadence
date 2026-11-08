/// A [JwksFetch] that gets the JWK set over HTTPS with `dart:io`.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:cadence_contract/cadence_contract.dart';

import 'jwks_cache.dart';

/// Makes a [JwksFetch] that gets the document with an [HttpClient].
///
/// The fetch obeys these rules:
///
/// - The location must use `https`. The fetch accepts `http` only for a loopback host, for a local issuer.
/// - The response must have the status `200`. The fetch does not follow a redirect, so a `3xx` status fails.
/// - The body must be JSON, and must not be larger than [maxBytes].
/// - The fetch must end in [timeout].
///
/// If a rule fails, the result is a `Fail` with `UpstreamFailed` or `UpstreamTimedOut`. The fetch does not throw.
JwksFetch httpJwksFetch({
  HttpClient? client,
  Duration timeout = const Duration(seconds: 5),
  int maxBytes = 512 * 1024,
}) {
  final http = client ?? HttpClient();
  return (uri) async {
    if (uri.scheme != 'https' && !(uri.scheme == 'http' && _isLoopback(uri.host))) {
      return Fail(Issues.single(UpstreamFailed('jwks', cause: 'The JWKS location must use https: $uri')));
    }
    try {
      return await _get(http, uri, maxBytes).timeout(timeout);
    } on TimeoutException {
      return Fail(Issues.single(const UpstreamTimedOut('jwks')));
    } on Object catch (error) {
      return Fail(Issues.single(UpstreamFailed('jwks', cause: error)));
    }
  };
}

Future<Checked<JwksResponse>> _get(HttpClient http, Uri uri, int maxBytes) async {
  final request = await http.getUrl(uri);
  // Do not follow a redirect. A redirect can send the fetch to `http` or to an internal host. Then an attacker can
  // give the keys that sign the tokens.
  request.followRedirects = false;
  request.headers.set(HttpHeaders.acceptHeader, 'application/json');
  final response = await request.close();
  if (response.statusCode != HttpStatus.ok) {
    await response.drain<void>();
    return Fail(Issues.single(UpstreamFailed('jwks', upstreamStatus: response.statusCode)));
  }
  final bytes = <int>[];
  await for (final chunk in response) {
    bytes.addAll(chunk);
    if (bytes.length > maxBytes) {
      return Fail(Issues.single(UpstreamFailed('jwks', cause: 'The JWKS is larger than $maxBytes bytes.')));
    }
  }
  final maxAge = maxAgeOf(response.headers.value(HttpHeaders.cacheControlHeader));
  return Pass(JwksResponse(jsonDecode(utf8.decode(bytes)), maxAge: maxAge));
}

bool _isLoopback(String host) => host == 'localhost' || (InternetAddress.tryParse(host)?.isLoopback ?? false);

final _maxAge = RegExp(r'(?:^|,)\s*max-age\s*=\s*"?(\d+)"?\s*(?:,|$)', caseSensitive: false);

/// Gives the `max-age` of a `Cache-Control` header, or `null` if the header has no `max-age`.
///
/// If the header has `no-store` or `no-cache`, the result is zero. Then the cache uses `JwksPolicy.minAge`.
Duration? maxAgeOf(String? cacheControl) {
  if (cacheControl == null) return null;
  final lower = cacheControl.toLowerCase();
  if (lower.contains('no-store') || lower.contains('no-cache')) return .zero;
  final match = _maxAge.firstMatch(cacheControl);
  if (match == null) return null;
  // A very large value does not fit in an `int`. The cache limits the age to `JwksPolicy.maxAge` in all cases.
  final seconds = int.tryParse(match.group(1)!) ?? _longest;
  return Duration(seconds: seconds > _longest ? _longest : seconds);
}

/// One year, in seconds.
const _longest = 365 * 24 * 60 * 60;
