/// A small token issuer for local development and tests.
library;

import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:ed25519_edwards/ed25519_edwards.dart' as ed;
import 'package:pointycastle/export.dart' hide Padding, State;

import 'jwk.dart';
import 'jwks_cache.dart';
import 'jwt_verifier.dart';

/// Signs tokens with its own key, and gives its own JWK set and discovery document.
///
/// The key is Ed25519 (EdDSA) by default. Give `JwsAlgorithm.rs256` for a provider that accepts only RS256.
///
/// Use it on a local machine and in tests only. With it, the real verification code runs without an identity
/// provider. Do not use it in production. It is not an identity provider, and it does not check who asks for a
/// token.
base class LocalIssuer {
  /// Makes the issuer.
  ///
  /// If you give a [seed] of 32 bytes, the key is always the same. Thus the tokens stay valid after a restart.
  /// The [algorithm] must be `JwsAlgorithm.edDsa` or `JwsAlgorithm.rs256`. An RS256 key takes approximately one second
  /// to make.
  LocalIssuer({
    this.issuer = 'http://localhost:8787',
    required this.audience,
    String keyId = 'local-1',
    this.tenantClaim = 'tenant',
    JwsAlgorithm algorithm = JwsAlgorithm.edDsa,
    List<int>? seed,
    this.clock = const Clock.system(),
  }) : key = LocalIssuerKey(keyId: keyId, algorithm: algorithm, seed: seed);

  /// The `iss` of the tokens. It has no trailing slash.
  final String issuer;

  /// The `aud` of the tokens.
  final String audience;

  /// The claim with the tenant.
  final String tenantClaim;

  /// The source of the current time.
  final Clock clock;

  /// The key that signs the tokens, with its `kid`, its algorithm and its JWK set.
  final LocalIssuerKey key;

  /// The location of the discovery document.
  Uri get discoveryUri => Uri.parse('$_base/.well-known/openid-configuration');

  /// The location of the JWK set.
  Uri get jwksUri => Uri.parse('$_base/.well-known/jwks.json');

  /// The [issuer] without a trailing slash.
  String get _base => issuer.endsWith('/') ? issuer.substring(0, issuer.length - 1) : issuer;

  /// The rules that accept the tokens of this issuer.
  JwtRules get rules => .new(issuer: issuer, audience: audience, algorithms: {key.algorithm});

  /// The OIDC discovery document.
  Map<String, Object?> get discovery => {
    'issuer': issuer,
    'jwks_uri': '$jwksUri',
    'id_token_signing_alg_values_supported': [key.algorithm.id],
  };

  /// A [JwksFetch] that gives the [discovery] document and the JWK set of the [key] from memory. Other locations give `404`.
  JwksFetch get fetch => (uri) async {
    if (uri == discoveryUri) return Pass(JwksResponse(discovery));
    if (uri == jwksUri) return Pass(JwksResponse(key.jwks));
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
    return key.sign(all);
  }

  @override
  String toString() => 'LocalIssuer($issuer)';
}

/// The key of a [LocalIssuer]: it signs the tokens, and gives the JWK set with its public key.
final class LocalIssuerKey {
  /// Makes the key.
  ///
  /// If you give a [seed] of 32 bytes, the key is always the same. The [algorithm] must be `JwsAlgorithm.edDsa` or
  /// `JwsAlgorithm.rs256`. An RS256 key takes approximately one second to make.
  LocalIssuerKey({this.keyId = 'local-1', this.algorithm = JwsAlgorithm.edDsa, List<int>? seed})
    : _key = algorithm == .rs256 ? _RsaKey(seed) : _EdKey(seed);

  /// The `kid` of the key.
  final String keyId;

  /// The algorithm of the signatures.
  final JwsAlgorithm algorithm;

  final _Key _key;

  /// The JWK set with the public key.
  Map<String, Object?> get jwks => {
    'keys': [
      {..._key.publicJwk, 'kid': keyId, 'alg': algorithm.id, 'use': 'sig'},
    ],
  };

  /// Signs [claims] with this key. The [header] replaces the values of the default header.
  ///
  /// Tests use it to make tokens that are not correct.
  String sign(Map<String, Object?> claims, {Map<String, Object?> header = const {}}) {
    final input = '${encodePart({'alg': algorithm.id, 'typ': 'JWT', 'kid': keyId, ...header})}.${encodePart(claims)}';
    return '$input.${_base64(_key.sign(Uint8List.fromList(ascii.encode(input))))}';
  }

  @override
  String toString() => 'LocalIssuerKey($keyId, ${algorithm.id})';
}

/// Encodes [value] as JSON in base64url without padding: one part of a compact JWS.
String encodePart(Object? value) => _base64(utf8.encode(jsonEncode(value)));

String _base64(List<int> bytes) => base64Url.encode(bytes).replaceAll('=', '');

int _seconds(DateTime time) => time.millisecondsSinceEpoch ~/ Duration.millisecondsPerSecond;

/// A private key that signs, and its public JWK.
sealed class _Key {
  Map<String, Object?> get publicJwk;

  List<int> sign(Uint8List input);
}

final class _EdKey implements _Key {
  _EdKey(List<int>? seed)
    : _private = seed == null ? ed.generateKey().privateKey : ed.newKeyFromSeed(Uint8List.fromList(seed));

  final ed.PrivateKey _private;

  @override
  Map<String, Object?> get publicJwk => {'kty': 'OKP', 'crv': 'Ed25519', 'x': _base64(ed.public(_private).bytes)};

  @override
  List<int> sign(Uint8List input) => ed.sign(_private, input);
}

final class _RsaKey implements _Key {
  factory _RsaKey(List<int>? seed) {
    final random = FortunaRandom()..seed(KeyParameter(Uint8List.fromList(seed ?? _secureBytes())));
    final generator = RSAKeyGenerator()
      ..init(ParametersWithRandom(RSAKeyGeneratorParameters(BigInt.from(65537), 2048, 64), random));
    final pair = generator.generateKeyPair();
    return _RsaKey._(pair.publicKey, pair.privateKey);
  }

  _RsaKey._(this._public, this._private);

  final RSAPublicKey _public;
  final RSAPrivateKey _private;

  @override
  Map<String, Object?> get publicJwk => {
    'kty': 'RSA',
    'n': _base64(_bytes(_public.modulus!)),
    'e': _base64(_bytes(_public.exponent!)),
  };

  @override
  List<int> sign(Uint8List input) {
    final signer = RSASigner(SHA256Digest(), '0609608648016503040201')
      ..init(true, PrivateKeyParameter<RSAPrivateKey>(_private));
    return signer.generateSignature(input).bytes;
  }

  static List<int> _secureBytes() {
    final random = Random.secure();
    return [for (var i = 0; i < _seedBytes; i++) random.nextInt(_byteValues)];
  }

  static List<int> _bytes(BigInt value) {
    final hex = value.toRadixString(16);
    final even = hex.length.isOdd ? '0$hex' : hex;
    return [for (var i = 0; i < even.length; i += 2) int.parse(even.substring(i, i + 2), radix: 16)];
  }
}

/// The length in bytes of the seed of a key.
const _seedBytes = 32;

/// The number of values of a byte.
const _byteValues = 256;
