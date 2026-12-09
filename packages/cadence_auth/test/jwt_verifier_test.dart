import 'dart:convert';

import 'package:cadence_auth/cadence_auth.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:crypto/crypto.dart' show Hmac, sha256;
import 'package:test/test.dart';

import 'support/test_keys.dart';

const rules = JwtRules(issuer: 'https://id.example', audience: 'shop-api');
final now = DateTime.utc(2026, 12, 8, 12);
final seconds = now.millisecondsSinceEpoch ~/ 1000;

Map<String, Object?> claims([Map<String, Object?> changes = const {}]) => {
  'iss': 'https://id.example',
  'aud': 'shop-api',
  'sub': 'stf_1',
  'iat': seconds - 60,
  'exp': seconds + 300,
  ...changes,
};

JwtVerifier verifier([JwtRules value = rules]) => JwtVerifier(value, clock: MkClock(now));

/// Gives the internal reason of a failed verification, or `null` for a pass.
String? reasonOf(Checked<Jwt> checked) => switch (checked) {
  Pass() => null,
  Fail(:final issues) => (issues.single.kind as AuthenticationInvalid).reason,
};

void main() {
  late TestKey rs256;
  late TestKey ps256;
  late TestKey es256;
  late TestKey edDsa;

  setUpAll(() {
    rs256 = TestKey.rsa(.rs256);
    ps256 = TestKey.rsa(.ps256, kid: 'pss');
    es256 = TestKey.ec();
    edDsa = TestKey.ed25519();
  });

  for (final (name, keyOf) in <(String, TestKey Function())>[
    ('RS256', () => rs256),
    ('PS256', () => ps256),
    ('ES256', () => es256),
    ('EdDSA', () => edDsa),
  ]) {
    test('a token of $name passes, and gives its claims', () {
      final key = keyOf();
      final checked = verifier().verify(key.set, key.token(claims()));
      expect(reasonOf(checked), isNull);
      final jwt = checked.valueOrNull!;
      expect((jwt.algorithm, jwt.subject, jwt.header['kid']), (key.algorithm, 'stf_1', key.jwk['kid']));
      expect(jwt.expiresAt, DateTime.fromMillisecondsSinceEpoch((seconds + 300) * 1000, isUtc: true));
    });
  }

  test('a failure is a 401 authentication_invalid, and the reason is not in the params', () {
    final issue = verifier().verify(rs256.set, 'not-a-token').issuesOrNull!.single;
    expect((issue.code, issue.kind.descriptor.status), ('cadence.authentication_invalid', 401));
    expect(issue.kind.params, isEmpty);
    expect((issue.kind as AuthenticationInvalid).reason, 'malformed');
  });

  for (final (name, tokenOf) in <(String, String Function(List<String> good))>[
    ('two parts', (good) => '${good[0]}.${good[1]}'),
    ('four parts', (good) => '${good[0]}.${good[1]}.${good[2]}.x'),
    ('an empty signature', (good) => '${good[0]}.${good[1]}.'),
    ('padding', (good) => '${good[0]}.${good[1]}.${good[2]}='),
    ('a character outside base64url', (good) => '${good[0]}+.${good[1]}.${good[2]}'),
    ('a header that is not an object', (good) => '${part('text')}.${good[1]}.${good[2]}'),
    (
      'a header that is not JSON',
      (good) => '${base64Url.encode(utf8.encode('{')).replaceAll('=', '')}.${good[1]}.${good[2]}',
    ),
    (
      'a critical header',
      (_) => rs256.token(
        claims(),
        header: {
          'crit': ['b64'],
        },
      ),
    ),
    ('a length over the limit', (_) => rs256.token(claims({'pad': 'x' * JwtVerifier.maxLength}))),
    ('parts that are not JSON', (_) => 'AB.AB.AB'),
    ('a short signature', (good) => '${good[0]}.${good[1]}.AB'),
  ]) {
    test('a token with $name is malformed', () {
      final token = tokenOf(rs256.token(claims()).split('.'));
      expect(reasonOf(verifier().verify(rs256.set, token)), 'malformed');
    });
  }

  test('alg none, HS256 with the public key and an algorithm outside the rules are refused', () {
    final body = part(claims());
    final none = '${part({'alg': 'none', 'kid': 'rsa'})}.$body.';
    expect(reasonOf(verifier().verify(rs256.set, '${none}AA')), 'algorithm');

    // The classic attack: sign with HMAC, and use the public key as the secret.
    final input = '${part({'alg': 'HS256', 'kid': 'rsa'})}.$body';
    final mac = Hmac(sha256, utf8.encode(jsonEncode(rs256.jwk))).convert(ascii.encode(input)).bytes;
    final hs256 = '$input.${base64Url.encode(mac).replaceAll('=', '')}';
    expect(reasonOf(verifier().verify(rs256.set, hs256)), 'algorithm');

    const onlyEd = JwtRules(issuer: 'https://id.example', audience: 'shop-api', algorithms: {.edDsa});
    expect(reasonOf(verifier(onlyEd).verify(rs256.set, rs256.token(claims()))), 'algorithm');
  });

  test('a token with no key for its kid or its algorithm is unknown_key', () {
    expect(reasonOf(verifier().verify(rs256.set, rs256.token(claims(), header: {'kid': 'other'}))), 'unknown_key');
    expect(reasonOf(verifier().verify(rs256.set, es256.token(claims()))), 'unknown_key');
    // An EC token with the kid of an RSA key does not use the RSA key.
    expect(reasonOf(verifier().verify(rs256.set, es256.token(claims(), header: {'kid': 'rsa'}))), 'unknown_key');
    final pinned = JwkSet.parse({
      'keys': [
        {...rs256.jwk, 'alg': 'PS256'},
      ],
    }).valueOrNull!;
    expect(reasonOf(verifier().verify(pinned, rs256.token(claims()))), 'unknown_key');
  });

  test('a token without a kid uses each key that supports its algorithm', () {
    final keys = JwkSet([...es256.set.keys, ...rs256.set.keys]);
    expect(reasonOf(verifier().verify(keys, rs256.token(claims(), header: {'kid': null}))), isNull);
  });

  test('an edited payload or a signature of an other key is refused', () {
    final [header, _, signature] = rs256.token(claims()).split('.');
    final edited = '$header.${part(claims({'sub': 'stf_2'}))}.$signature';
    expect(reasonOf(verifier().verify(rs256.set, edited)), 'signature');

    final other = TestKey.ed25519();
    expect(reasonOf(verifier().verify(edDsa.set, other.token(claims()))), 'signature');
    final es = es256.token(claims()).split('.');
    expect(reasonOf(verifier().verify(es256.set, '${es[0]}.${es[1]}.AAAA')), 'signature');
  });

  test('the issuer must be equal, and the audience must contain the audience of the rules', () {
    String? check(Map<String, Object?> changes) => reasonOf(verifier().verify(edDsa.set, edDsa.token(claims(changes))));
    expect(check({'iss': 'https://id.example/'}), 'issuer');
    expect(check({'iss': null}), 'issuer');
    expect(check({'aud': 'other-api'}), 'audience');
    expect(check({'aud': null}), 'audience');
    expect(
      check({
        'aud': ['other-api', 'shop-api'],
      }),
      isNull,
    );
  });

  for (final (changes, reason) in <(Map<String, Object?>, String?)>[
    ({'exp': seconds - 61}, 'expired'),
    ({'exp': seconds - 59}, null),
    ({'exp': null}, 'expired'),
    ({'exp': 'tomorrow'}, 'expired'),
    ({'exp': 1e20}, 'expired'),
    ({'nbf': -1e20}, null),
    ({'nbf': seconds + 61}, 'not_yet_valid'),
    ({'nbf': seconds + 59}, null),
    ({'iat': seconds + 61}, 'not_yet_valid'),
  ]) {
    test('with a clock skew of 60 seconds, the claims $changes give the reason $reason', () {
      expect(reasonOf(verifier().verify(edDsa.set, edDsa.token(claims(changes)))), reason);
    });
  }

  test('the token type is in the typ header or in a claim', () {
    const header = JwtRules(issuer: 'https://id.example', audience: 'shop-api', type: JwtType.header('at+jwt'));
    expect(reasonOf(verifier(header).verify(edDsa.set, edDsa.token(claims(), header: {'typ': 'at+jwt'}))), isNull);
    final long = edDsa.token(claims(), header: {'typ': 'Application/AT+JWT'});
    expect(reasonOf(verifier(header).verify(edDsa.set, long)), isNull);
    expect(reasonOf(verifier(header).verify(edDsa.set, edDsa.token(claims(), header: {'typ': 'JWT'}))), 'token_type');

    const claim = JwtRules(
      issuer: 'https://id.example',
      audience: 'shop-api',
      type: JwtType.claim('token_use', 'access'),
    );
    expect(reasonOf(verifier(claim).verify(edDsa.set, edDsa.token(claims({'token_use': 'access'})))), isNull);
    expect(reasonOf(verifier(claim).verify(edDsa.set, edDsa.token(claims({'token_use': 'id'})))), 'token_type');
  });

  test('with a maximum age, an old token or a token without iat is too_old', () {
    const aged = JwtRules(issuer: 'https://id.example', audience: 'shop-api', maxTokenAge: Duration(minutes: 5));
    String? check(Map<String, Object?> changes) =>
        reasonOf(verifier(aged).verify(edDsa.set, edDsa.token(claims(changes))));
    expect(check({'iat': seconds - 300}), isNull);
    expect(check({'iat': seconds - 361}), 'too_old');
    expect(check({'iat': null}), 'too_old');
  });
}
