import 'package:cadence_auth/cadence_auth.dart';
import 'package:test/test.dart';

import 'support/test_keys.dart';

void main() {
  test('the set keeps the keys that sign, and skips the other keys', () {
    final rsa = TestKey.rsa(JwsAlgorithm.rs256);
    final ec = TestKey.ec();
    final ed = TestKey.ed25519();
    final checked = JwkSet.parse({
      'keys': [
        rsa.jwk,
        {...ec.jwk, 'use': 'sig', 'alg': 'ES256'},
        ed.jwk,
        {...rsa.jwk, 'use': 'enc'},
        {...rsa.jwk, 'alg': 'RS512'},
        {...ec.jwk, 'alg': 'RS256'},
        {...ec.jwk, 'crv': 'P-384'},
        {'kty': 'oct', 'k': 'c2VjcmV0'},
      ],
    });
    final keys = checked.valueOrNull!.keys;
    expect([for (final key in keys) key.runtimeType], [RsaJwk, EcJwk, OkpJwk]);
    expect([for (final key in keys) key.keyId], ['rsa', 'ec', 'ed']);
    expect(keys[1].algorithm, JwsAlgorithm.es256);
  });

  test('the set gives every problem of every key, with its pointer', () {
    final rsa = TestKey.rsa(JwsAlgorithm.rs256);
    final small = TestKey.rsa(JwsAlgorithm.rs256, bits: 1024);
    final checked = JwkSet.parse({
      'keys': [
        {'kty': 'RSA', 'n': rsa.jwk['n']},
        {'kty': 'EC', 'crv': 'P-256', 'x': 'a+b', 'y': 'AQ'},
        {'kty': 'OKP', 'crv': 'Ed25519', 'x': 'AQID'},
        small.jwk,
        'text',
      ],
    });
    final issues = checked.issuesOrNull!;
    expect(
      [for (final issue in issues) (issue.code, issue.at.pointer)],
      [
        ('cadence.required', '/keys/0/e'),
        ('cadence.invalid_format', '/keys/1/x'),
        ('cadence.too_small', '/keys/2/x'),
        ('cadence.too_small', '/keys/3/n'),
        ('cadence.type_mismatch', '/keys/4'),
      ],
    );
  });

  test('a document without a keys list is a Fail', () {
    expect(JwkSet.parse({'key': <Object?>[]}).issuesOrNull?.single.code, 'cadence.required');
    expect(JwkSet.parse(null).isFail, isTrue);
  });
}
