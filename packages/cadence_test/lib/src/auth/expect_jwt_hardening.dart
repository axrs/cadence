/// A test helper that sends the classic attacks on JWT verification to an app.
library;

import 'dart:convert';

import 'package:cadence_auth/cadence_auth.dart';
import 'package:crypto/crypto.dart';
import 'package:matcher/expect.dart';

import '../issue_matchers.dart';
import '../mk_app.dart';
import '../mk_request.dart';
import '../trace_matchers.dart';
import 'mk_issuer.dart';

/// Checks that the app refuses the classic attacks on JWT verification.
///
/// The helper does these steps:
///
/// 1. Send [request] with a correct token of [issuer] for [sub], with the [scopes] and the [claims]. The status must
///    not be `401`.
/// 2. Send [request] with each attack. Each response must be `401` with `cadence.authentication_invalid`. The trace
///    must have the note `auth.reason` with the reason of the attack.
///
/// The attacks are:
///
/// - `alg: none` with no signature.
/// - `HS256`, signed with the public key as the secret.
/// - A forged `kid`.
/// - A wrong `iss`.
/// - No `aud`.
/// - An `aud` of another client.
/// - An `exp` in the past.
/// - An `nbf` in the future.
/// - A correct token with an edited payload.
///
/// Give the app an authenticator from `Oidc.forTest(issuer)`, or a preset with the keys of [issuer]. For a preset
/// that reads the audience from another claim, give the [audienceClaim], for example `client_id`.
Future<void> expectJwtHardening<D>(
  MkApp<D> app,
  MkIssuer issuer, {
  required MkRequest request,
  String sub = 'mk_user',
  Set<String> scopes = const {},
  Map<String, Object?> claims = const {},
  String audienceClaim = 'aud',
}) async {
  final good = issuer.token(sub: sub, scopes: scopes, claims: claims);
  final accepted = await app.send(request.bearer(good));
  expect(accepted.status, isNot(401), reason: 'A correct token of ${issuer.issuer} must pass.');

  final attacks = _attacksOf(issuer, good, (sub: sub, audienceClaim: audienceClaim));
  for (final MapEntry(key: attack, value: (token, reason)) in attacks.entries) {
    final response = await app.send(request.bearer(token));
    expect(response.status, 401, reason: 'The app must refuse $attack.');
    expect(response, hasIssue(code: 'cadence.authentication_invalid'), reason: attack);
    expect(response.trace, hasNote('auth.reason', reason), reason: attack);
  }
}

/// Gives each attack on the [good] token, with its token and the reason that the app must give.
Map<String, (String, String)> _attacksOf(MkIssuer issuer, String good, ({String sub, String audienceClaim}) of) {
  final [header, payload, signature] = good.split('.');
  final all = jsonDecode(utf8.decode(base64Url.decode(base64Url.normalize(payload)))) as Map<String, Object?>;
  String signed(Map<String, Object?> changes) =>
      issuer.key.sign({...all, ...changes}..removeWhere((_, v) => v == null));
  final now = issuer.clock.now().millisecondsSinceEpoch ~/ 1000;
  return {
    'alg none': ('${encodePart({'alg': 'none', 'typ': 'JWT'})}.$payload.', 'malformed'),
    'base64url with bits after the end': ('AB.AB.AB', 'malformed'),
    'a signature of two characters': ('$header.$payload.AB', 'malformed'),
    'HS256 with the public key': (_hsToken(issuer, payload), 'algorithm'),
    'a forged kid': (issuer.key.sign(all, header: {'kid': 'forged'}), 'unknown_key'),
    'a wrong iss': (signed({'iss': '${issuer.issuer}/other'}), 'issuer'),
    'no ${of.audienceClaim}': (signed({of.audienceClaim: null}), 'audience'),
    'the ${of.audienceClaim} of an other client': (signed({of.audienceClaim: 'other-client'}), 'audience'),
    'an exp in the past': (signed({'exp': now - 3600}), 'expired'),
    'an nbf in the future': (signed({'nbf': now + 3600}), 'not_yet_valid'),
    'an edited payload': ('$header.${encodePart({...all, 'sub': '${of.sub}_other'})}.$signature', 'signature'),
  };
}

/// Gives a token with the [payload], signed with HS256 and the public keys of the [issuer] as the secret.
String _hsToken(MkIssuer issuer, String payload) {
  final input = '${encodePart({'alg': 'HS256', 'typ': 'JWT', 'kid': issuer.key.keyId})}.$payload';
  final signature = Hmac(sha256, utf8.encode(jsonEncode(issuer.key.jwks['keys']))).convert(ascii.encode(input)).bytes;
  return '$input.${base64Url.encode(signature).replaceAll('=', '')}';
}
