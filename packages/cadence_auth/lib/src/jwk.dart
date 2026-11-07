/// The public keys that verify the signature of a JWT (RFC 7517).
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:cadence_contract/cadence_contract.dart';
import 'package:ed25519_edwards/ed25519_edwards.dart' as ed;
import 'package:pointycastle/export.dart';

/// An algorithm of a JWS signature that the verifier accepts.
///
/// The list has only asymmetric algorithms. It does not have `none` or `HS*`. A key from a JWKS is public, thus a
/// symmetric algorithm with that key is not safe.
enum JwsAlgorithm {
  /// RSASSA-PKCS1-v1_5 with SHA-256.
  rs256('RS256'),

  /// RSASSA-PSS with SHA-256.
  ps256('PS256'),

  /// ECDSA with the P-256 curve and SHA-256.
  es256('ES256'),

  /// EdDSA with the Ed25519 curve.
  edDsa('EdDSA');

  const JwsAlgorithm(this.id);

  /// The value of the `alg` header.
  final String id;

  /// Gives the algorithm with the [id], or `null` if the verifier does not accept that algorithm.
  static JwsAlgorithm? parse(Object? id) => values.where((algorithm) => algorithm.id == id).firstOrNull;
}

/// A public key of a JWK set. It verifies the signatures of one key type.
sealed class Jwk {
  const Jwk({this.keyId, this.algorithm});

  /// The minimum size of an RSA key, in bits.
  static const minRsaBits = 2048;

  /// The `kid` of the key, or `null`.
  final String? keyId;

  /// The `alg` of the key, or `null`. If the key has an algorithm, it verifies only that algorithm.
  final JwsAlgorithm? algorithm;

  /// Whether the key can verify a signature of the [algorithm].
  bool supports(JwsAlgorithm algorithm) =>
      (this.algorithm == null || this.algorithm == algorithm) && _algorithms.contains(algorithm);

  Set<JwsAlgorithm> get _algorithms;

  /// Whether [signature] is a correct signature of [input] with the [algorithm]. This method does not throw.
  bool verify(JwsAlgorithm algorithm, Uint8List input, Uint8List signature) {
    if (!supports(algorithm)) return false;
    try {
      return _verify(algorithm, input, signature);
    } on Object {
      // The libraries throw for some signatures that are not correct. Such a signature is not valid.
      return false;
    }
  }

  bool _verify(JwsAlgorithm algorithm, Uint8List input, Uint8List signature);
}

/// An RSA public key (`kty: RSA`). It verifies RS256 and PS256.
final class RsaJwk extends Jwk {
  /// Makes the key with the modulus [n] and the exponent [e].
  const RsaJwk({required this.n, required this.e, super.keyId, super.algorithm});

  /// The modulus.
  final BigInt n;

  /// The public exponent.
  final BigInt e;

  @override
  Set<JwsAlgorithm> get _algorithms => const {JwsAlgorithm.rs256, JwsAlgorithm.ps256};

  @override
  bool _verify(JwsAlgorithm algorithm, Uint8List input, Uint8List signature) {
    final key = PublicKeyParameter<RSAPublicKey>(RSAPublicKey(n, e));
    if (algorithm == .rs256) {
      final signer = RSASigner(SHA256Digest(), '0609608648016503040201')..init(false, key);
      return signer.verifySignature(input, RSASignature(signature));
    }
    // The salt of PS256 has the length of the SHA-256 digest. The verification does not use the random source.
    final signer = PSSSigner(RSAEngine(), SHA256Digest(), SHA256Digest())
      ..init(false, ParametersWithSaltConfiguration(key, FortunaRandom(), 32));
    return signer.verifySignature(input, PSSSignature(signature));
  }
}

/// An elliptic curve public key on the P-256 curve (`kty: EC`, `crv: P-256`). It verifies ES256.
final class EcJwk extends Jwk {
  /// Makes the key with the point ([x], [y]).
  const EcJwk({required this.x, required this.y, super.keyId, super.algorithm});

  /// The x coordinate of the point.
  final BigInt x;

  /// The y coordinate of the point.
  final BigInt y;

  @override
  Set<JwsAlgorithm> get _algorithms => const {JwsAlgorithm.es256};

  @override
  bool _verify(JwsAlgorithm algorithm, Uint8List input, Uint8List signature) {
    // A JWS signature of ES256 is the 32 bytes of r, then the 32 bytes of s (RFC 7518, section 3.4).
    if (signature.length != 64) return false;
    final domain = ECCurve_secp256r1();
    final point = domain.curve.createPoint(x, y);
    final signer = ECDSASigner(SHA256Digest())
      ..init(false, PublicKeyParameter<ECPublicKey>(ECPublicKey(point, domain)));
    return signer.verifySignature(
      input,
      ECSignature(_unsigned(signature.sublist(0, 32)), _unsigned(signature.sublist(32))),
    );
  }
}

/// An Ed25519 public key (`kty: OKP`, `crv: Ed25519`). It verifies EdDSA.
final class OkpJwk extends Jwk {
  /// Makes the key with the 32 bytes of the public key [x].
  const OkpJwk({required this.x, super.keyId, super.algorithm});

  /// The public key.
  final Uint8List x;

  @override
  Set<JwsAlgorithm> get _algorithms => const {JwsAlgorithm.edDsa};

  @override
  bool _verify(JwsAlgorithm algorithm, Uint8List input, Uint8List signature) =>
      ed.verify(ed.PublicKey(x), input, signature);
}

/// A set of public keys (a JWKS).
final class JwkSet {
  /// Makes the set with the [keys].
  const JwkSet(this.keys);

  /// The keys that the verifier can use.
  final List<Jwk> keys;

  /// Reads a JWK set document, for example the body of a `jwks_uri`.
  ///
  /// The result does not have a key that the verifier cannot use. Such keys are:
  ///
  /// - A key of an other type or curve.
  /// - A key with a `use` that is not `sig`.
  /// - A key with an `alg` that the verifier does not accept.
  ///
  /// If a key that the verifier can use has a field that is not correct, the result is a `Fail`. The `Fail` gives all
  /// the problems of all the keys. This method does not throw.
  static Checked<JwkSet> parse(Object? document) {
    if (document case {'keys': final List<Object?> entries}) {
      final keys = <Jwk>[];
      final issues = <Issue>[];
      for (final (index, entry) in entries.indexed) {
        final at = IssuePath.root / 'keys' / index;
        if (entry is! Map<String, Object?>) {
          issues.add(
            Issue(
              TypeMismatch(expected: .object, received: _typeOf(entry)),
              at: at,
            ),
          );
          continue;
        }
        switch (_parseKey(entry, at)) {
          case Pass(:final value?):
            keys.add(value);
          case Pass():
            break;
          case Fail(issues: final problems):
            issues.addAll(problems);
        }
      }
      return switch (Issues.tryOf(issues)) {
        final found? => Fail(found),
        null => Pass(JwkSet(List.unmodifiable(keys))),
      };
    }
    return Fail(Issues.single(const Required(), at: IssuePath.root / 'keys'));
  }
}

/// Reads one key. A `Pass(null)` is a key that the verifier cannot use.
Checked<Jwk?> _parseKey(Map<String, Object?> data, IssuePath at) {
  final use = data['use'];
  if (use != null && use != 'sig') return const Pass(null);
  final algorithm = JwsAlgorithm.parse(data['alg']);
  if (data['alg'] != null && algorithm == null) return const Pass(null);
  final keyId = data['kid'] is String ? data['kid']! as String : null;
  final issues = <Issue>[];
  Uint8List? bytes(String name) {
    final value = data[name];
    final decoded = value is String ? decodeBase64Url(value) : null;
    if (decoded == null || decoded.isEmpty) {
      issues.add(Issue(value == null ? const Required() : const InvalidFormat(.base64url), at: at / name));
    }
    return decoded;
  }

  final Jwk? key;
  switch ((data['kty'], data['crv'])) {
    case ('RSA', _):
      final n = bytes('n');
      final e = bytes('e');
      key = n == null || e == null
          ? null
          : RsaJwk(n: _unsigned(n), e: _unsigned(e), keyId: keyId, algorithm: algorithm);
      if (key case RsaJwk(:final n) when n.bitLength < Jwk.minRsaBits) {
        issues.add(
          Issue(
            const TooSmall(Bound(measure: .bytes, limit: Jwk.minRsaBits ~/ 8)),
            at: at / 'n',
          ),
        );
      }
    case ('EC', 'P-256'):
      final x = bytes('x');
      final y = bytes('y');
      key = x == null || y == null ? null : EcJwk(x: _unsigned(x), y: _unsigned(y), keyId: keyId, algorithm: algorithm);
    case ('OKP', 'Ed25519'):
      final x = bytes('x');
      if (x != null && x.length != 32) {
        const bound = Bound(measure: .bytes, limit: 32);
        issues.add(Issue(x.length < 32 ? const TooSmall(bound) : const TooLarge(bound), at: at / 'x'));
      }
      key = x == null ? null : OkpJwk(x: x, keyId: keyId, algorithm: algorithm);
    default:
      return const Pass(null);
  }
  if (Issues.tryOf(issues) case final found?) return Fail(found);
  if (key != null && algorithm != null && !key.supports(algorithm)) return const Pass(null);
  return Pass(key);
}

final _base64UrlText = RegExp(r'^[A-Za-z0-9_-]*$');

/// Decodes base64url text without padding (RFC 7515, section 2). Gives `null` if the text is not correct.
///
/// This function does not throw. For example, the last character of `AB` has bits that are not 0, so `AB` gives
/// `null`.
Uint8List? decodeBase64Url(String text) {
  if (!_base64UrlText.hasMatch(text) || text.length % 4 == 1) return null;
  try {
    return base64Url.decode(base64Url.normalize(text));
  } on FormatException {
    return null;
  }
}

BigInt _unsigned(List<int> bytes) => bytes.fold(BigInt.zero, (value, byte) => (value << 8) | BigInt.from(byte));

DataType _typeOf(Object? value) => switch (value) {
  String() => .string,
  int() => .integer,
  num() => .number,
  bool() => .boolean,
  List() => .array,
  _ => .object,
};
