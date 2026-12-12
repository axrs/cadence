part of 'jwk.dart';

/// Reads the [entry] at [at] of the list `keys`. An entry that is not an object gives a `Fail` with `TypeMismatch`.
Checked<Jwk?> _parseEntry(IssuePath at, Object? entry) => entry is Map<String, Object?>
    ? _parseKey(at, entry)
    : Fail(
        Issues.single(
          TypeMismatch(expected: .object, received: _typeOf(entry)),
          at: at,
        ),
      );

/// Reads one key. A `Pass(null)` is a key that the verifier cannot use.
Checked<Jwk?> _parseKey(IssuePath at, Map<String, Object?> data) {
  final use = data['use'];
  if (use != null && use != 'sig') return const Pass(null);
  final algorithm = JwsAlgorithm.tryParse(data['alg']);
  if (data['alg'] != null && algorithm == null) return const Pass(null);
  final reader = _KeyReader(at, data, algorithm);
  final Jwk? key;
  switch ((data['kty'], data['crv'])) {
    case ('RSA', _):
      key = reader.rsa();
    case ('EC', 'P-256'):
      key = reader.ec();
    case ('OKP', 'Ed25519'):
      key = reader.okp();
    default:
      return const Pass(null);
  }
  if (Issues.tryOf(reader.issues) case final found?) return Fail(found);
  if (key != null && algorithm != null && !key.supports(algorithm)) return const Pass(null);
  return Pass(key);
}

/// Reads the parts of one key of a type, and collects the problems of the parts.
final class _KeyReader {
  _KeyReader(this.at, this.data, this.algorithm);

  /// The place of the key in the JWK set.
  final IssuePath at;

  /// The members of the key.
  final Map<String, Object?> data;

  /// The `alg` of the key, or `null`.
  final JwsAlgorithm? algorithm;

  /// The problems of the parts of the key.
  final issues = <Issue>[];

  /// The `kid` of the key, or `null`.
  String? get keyId => data['kid'] is String ? data['kid']! as String : null;

  /// Gives the bytes of the base64url member [name], or `null` after a problem if it is missing or empty.
  Uint8List? bytes(String name) {
    final value = data[name];
    final decoded = value is String ? decodeBase64Url(value) : null;
    if (decoded == null || decoded.isEmpty) {
      issues.add(Issue(value == null ? const Required() : const InvalidFormat(.base64url), at: at / name));
    }
    return decoded;
  }

  /// Reads an RSA key. A modulus of fewer than [Jwk.minRsaBits] bits is a problem.
  RsaJwk? rsa() {
    final n = bytes('n');
    final e = bytes('e');
    final key = n == null || e == null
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
    return key;
  }

  /// Reads an EC key on the curve P-256.
  EcJwk? ec() {
    final x = bytes('x');
    final y = bytes('y');
    return x == null || y == null ? null : EcJwk(x: _unsigned(x), y: _unsigned(y), keyId: keyId, algorithm: algorithm);
  }

  /// Reads an Ed25519 key. A key that does not have 32 bytes is a problem.
  OkpJwk? okp() {
    final x = bytes('x');
    if (x != null && x.length != _ed25519Bytes) {
      const bound = Bound(measure: .bytes, limit: _ed25519Bytes);
      issues.add(Issue(x.length < _ed25519Bytes ? const TooSmall(bound) : const TooLarge(bound), at: at / 'x'));
    }
    return x == null ? null : OkpJwk(x: x, keyId: keyId, algorithm: algorithm);
  }
}
