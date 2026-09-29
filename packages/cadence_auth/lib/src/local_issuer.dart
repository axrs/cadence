/// A small token issuer for local development and tests.
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:ed25519_edwards/ed25519_edwards.dart' as ed;

import 'jwks_cache.dart';
import 'jwt_verifier.dart';

/// Signs tokens with its own Ed25519 key, and gives its own JWK set and discovery document.
///
/// Use it on a local machine and in tests only. With it, the real verification code runs without an identity
/// provider. Do not use it in production: it is not an identity provider, and it does not check who asks for a
/// token.
class LocalIssuer {
  /// Makes the issuer.
  ///
  /// If you give a [seed] of 32 bytes, the key is always the same. Thus the tokens stay valid after a restart.
  LocalIssuer({
    this.issuer = 'http://localhost:8787',
    required this.audience,
    this.keyId = 'local-1',
    this.tenantClaim = 'tenant',
    List<int>? seed,
    this.clock = const Clock.system(),
  }) : _key = seed == null ? ed.generateKey().privateKey : ed.newKeyFromSeed(Uint8List.fromList(seed));

  /// The `iss` of the tokens. It has no trailing slash.
  final String issuer;

  /// The `aud` of the tokens.
  final String audience;

  /// The `kid` of the key.
  final String keyId;

  /// The claim with the tenant.
  final String tenantClaim;

  /// The source of the current time.
  final Clock clock;

  final ed.PrivateKey _key;

  /// The location of the discovery document.
  Uri get discoveryUri => Uri.parse('$issuer/.well-known/openid-configuration');

  /// The location of the JWK set.
  Uri get jwksUri => Uri.parse('$issuer/.well-known/jwks.json');

  /// The rules that accept the tokens of this issuer.
  JwtRules get rules => JwtRules(issuer: issuer, audience: audience);

  /// The JWK set with the public key.
  Map<String, Object?> get jwks => {
    'keys': [
      {'kty': 'OKP', 'crv': 'Ed25519', 'kid': keyId, 'alg': 'EdDSA', 'use': 'sig', 'x': _base64(ed.public(_key).bytes)},
    ],
  };

  /// The OIDC discovery document.
  Map<String, Object?> get discovery => {
    'issuer': issuer,
    'jwks_uri': '$jwksUri',
    'id_token_signing_alg_values_supported': ['EdDSA'],
  };

  /// A [JwksFetch] that gives the [discovery] document and the [jwks] from memory. Other locations give `404`.
  JwksFetch get fetch => (uri) async {
    if (uri == discoveryUri) return Pass(JwksResponse(discovery));
    if (uri == jwksUri) return Pass(JwksResponse(jwks));
    return Fail(Issues.single(const UpstreamFailed('jwks', upstreamStatus: 404)));
  };

  /// Makes a signed token for the subject [sub].
  ///
  /// - [scopes] go in the `scope` claim, separated by spaces.
  /// - [tenant] goes in the [tenantClaim].
  /// - [expiresIn] can be negative, for an expired token.
  /// - [authenticatedAt] goes in `auth_time`. The default is the current time.
  /// - [claims] replace the other claims. A `null` value removes a claim.
  String token({
    required String sub,
    Set<String> scopes = const {},
    String? tenant,
    Duration expiresIn = const Duration(hours: 1),
    DateTime? authenticatedAt,
    Map<String, Object?> claims = const {},
  }) {
    final now = clock.now();
    final all = <String, Object?>{
      'iss': issuer,
      'aud': audience,
      'sub': sub,
      'iat': _seconds(now),
      'exp': _seconds(now.add(expiresIn)),
      'auth_time': _seconds(authenticatedAt ?? now),
      if (scopes.isNotEmpty) 'scope': scopes.join(' '),
      tenantClaim: ?tenant,
      ...claims,
    }..removeWhere((_, value) => value == null);
    return sign(all);
  }

  /// Signs [claims] with the key of this issuer. The [header] replaces the values of the default header.
  ///
  /// Tests use it to make tokens that are not correct.
  String sign(Map<String, Object?> claims, {Map<String, Object?> header = const {}}) {
    final input = '${encodePart({'alg': 'EdDSA', 'typ': 'JWT', 'kid': keyId, ...header})}.${encodePart(claims)}';
    return '$input.${_base64(ed.sign(_key, Uint8List.fromList(ascii.encode(input))))}';
  }

  @override
  String toString() => 'LocalIssuer($issuer)';
}

/// Encodes [value] as JSON in base64url without padding: one part of a compact JWS.
String encodePart(Object? value) => _base64(utf8.encode(jsonEncode(value)));

String _base64(List<int> bytes) => base64Url.encode(bytes).replaceAll('=', '');

int _seconds(DateTime time) => time.millisecondsSinceEpoch ~/ 1000;
