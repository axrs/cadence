import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:cadence_auth/cadence_auth.dart';
import 'package:ed25519_edwards/ed25519_edwards.dart' as ed;
import 'package:pointycastle/export.dart';

/// A private key that signs test tokens, and its public JWK.
final class TestKey {
  TestKey._(this.algorithm, this.jwk, this._sign);

  /// Makes an RSA key of [bits] bits for RS256 or PS256.
  factory TestKey.rsa(JwsAlgorithm algorithm, {String kid = 'rsa', int bits = 2048}) {
    final generator = RSAKeyGenerator()
      ..init(ParametersWithRandom(RSAKeyGeneratorParameters(BigInt.from(65537), bits, 64), _random()));
    final pair = generator.generateKeyPair();
    final public = pair.publicKey;
    final private = PrivateKeyParameter<RSAPrivateKey>(pair.privateKey);
    return TestKey._(
      algorithm,
      {'kty': 'RSA', 'kid': kid, 'n': _encode(public.modulus!), 'e': _encode(public.exponent!)},
      (input) {
        if (algorithm == JwsAlgorithm.rs256) {
          final signer = RSASigner(SHA256Digest(), '0609608648016503040201')..init(true, private);
          return signer.generateSignature(input).bytes;
        }
        final signer = PSSSigner(RSAEngine(), SHA256Digest(), SHA256Digest())
          ..init(true, ParametersWithSaltConfiguration(private, _random(), 32));
        return signer.generateSignature(input).bytes;
      },
    );
  }

  /// Makes a P-256 key for ES256.
  factory TestKey.ec({String kid = 'ec'}) {
    final domain = ECCurve_secp256r1();
    final generator = ECKeyGenerator()..init(ParametersWithRandom(ECKeyGeneratorParameters(domain), _random()));
    final pair = generator.generateKeyPair();
    final point = pair.publicKey.Q!;
    final private = PrivateKeyParameter<ECPrivateKey>(pair.privateKey);
    return TestKey._(
      JwsAlgorithm.es256,
      {
        'kty': 'EC',
        'crv': 'P-256',
        'kid': kid,
        'x': _encode(point.x!.toBigInteger()!, 32),
        'y': _encode(point.y!.toBigInteger()!, 32),
      },
      (input) {
        final signer = ECDSASigner(SHA256Digest(), HMac(SHA256Digest(), 64))..init(true, private);
        final signature = signer.generateSignature(input) as ECSignature;
        return Uint8List.fromList([..._bytes(signature.r, 32), ..._bytes(signature.s, 32)]);
      },
    );
  }

  /// Makes an Ed25519 key for EdDSA.
  factory TestKey.ed25519({String kid = 'ed'}) {
    final pair = ed.generateKey();
    return TestKey._(
      JwsAlgorithm.edDsa,
      {'kty': 'OKP', 'crv': 'Ed25519', 'kid': kid, 'x': _base64(pair.publicKey.bytes)},
      (input) => ed.sign(pair.privateKey, input),
    );
  }

  final JwsAlgorithm algorithm;
  final Map<String, Object?> jwk;
  final Uint8List Function(Uint8List input) _sign;

  /// The key set with only this key.
  JwkSet get set => JwkSet.parse({
    'keys': [jwk],
  }).valueOrNull!;

  /// Signs the [claims]. The [header] replaces the values of the default header.
  String token(Map<String, Object?> claims, {Map<String, Object?> header = const {}}) {
    final input = '${part({'alg': algorithm.id, 'kid': jwk['kid'], ...header})}.${part(claims)}';
    return '$input.${_base64(_sign(Uint8List.fromList(ascii.encode(input))))}';
  }
}

/// Encodes [value] as JSON in base64url without padding.
String part(Object? value) => _base64(utf8.encode(jsonEncode(value)));

String _base64(List<int> bytes) => base64Url.encode(bytes).replaceAll('=', '');

String _encode(BigInt value, [int length = 0]) => _base64(_bytes(value, length));

List<int> _bytes(BigInt value, int length) {
  final raw = value.toRadixString(16);
  final hex = raw.length.isOdd ? '0$raw' : raw;
  final bytes = [for (var i = 0; i < hex.length; i += 2) int.parse(hex.substring(i, i + 2), radix: 16)];
  return [...List.filled(max(0, length - bytes.length), 0), ...bytes];
}

SecureRandom _random() {
  final seed = Random.secure();
  return FortunaRandom()..seed(KeyParameter(Uint8List.fromList(List.generate(32, (_) => seed.nextInt(256)))));
}
