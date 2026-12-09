import 'dart:math';

import 'package:cadence/cadence.dart';
import 'package:cadence_auth/cadence_auth.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:test/test.dart';

import 'support/test_keys.dart';

final now = DateTime.utc(2026, 12, 8, 12);
final seconds = now.millisecondsSinceEpoch ~/ 1000;

RawRequest request(Map<String, Object> headers) => RawRequest(
  method: HttpMethod.get,
  uri: Uri.parse('/orders'),
  headers: Headers.of(headers),
  body: RequestBody.empty(),
  meta: const RequestMeta(requestId: RequestId('req_1'), source: 'test'),
);

/// The two places of an API key in a request: the header x-api-key, and a Bearer credential.
final _keyPlaces = <(String, Map<String, Object> Function(ApiKey))>[
  ('x-api-key', (key) => {'x-api-key': '$key'}),
  ('Bearer', (key) => {'authorization': 'Bearer $key'}),
];

void main() {
  late TestKey jwtKey;
  late ApiKey apiKey;
  late AnyOf<String> anyOf;
  late List<String> lookups;

  setUpAll(() => jwtKey = TestKey.ed25519());

  setUp(() {
    lookups = [];
    final issued = ApiKeyIssuer(random: Random(1)).issue(owner: 'acct_1');
    apiKey = issued.key;
    anyOf = AnyOf<String>([
      BearerJwtAuthenticator<String>(
        rules: const JwtRules(issuer: 'https://id.example', audience: 'shop-api'),
        jwks: JwksCache(
          Uri.parse('https://id.example/jwks'),
          fetch: (_) async => Pass(
            JwksResponse({
              'keys': [jwtKey.jwk],
            }),
          ),
          clock: MkClock(now),
        ),
        clock: MkClock(now),
      ),
      ApiKeyAuthenticator<String>(
        lookup: (keyId, _) async {
          lookups.add(keyId);
          return Pass(keyId == issued.stored.keyId ? issued.stored : null);
        },
      ),
    ]);
  });

  String jwt([Map<String, Object?> changes = const {}]) => jwtKey.token({
    'iss': 'https://id.example',
    'aud': 'shop-api',
    'sub': 'stf_1',
    'exp': seconds + 300,
    ...changes,
  });

  test('a JWT goes to the JWT authenticator', () async {
    final user = await anyOf.authenticate(request({'authorization': 'Bearer ${jwt()}'}), 'd');
    expect((user as Authenticated).identity.kind, CredentialKind.user);
  });

  for (final (place, headersOf) in _keyPlaces) {
    test('an API key in $place goes to the key authenticator', () async {
      final machine = await anyOf.authenticate(request(headersOf(apiKey)), 'd');
      expect((machine as Authenticated).identity.kind, CredentialKind.apiKey);
    });
  }

  test('a refused JWT does not fall through to the API keys', () async {
    final outcome = await anyOf.authenticate(
      request({
        'authorization': 'Bearer ${jwt({'aud': 'other'})}',
      }),
      'd',
    );
    expect(((outcome as Refused).issues.single.kind as AuthenticationInvalid).reason, 'audience');
    expect(lookups, isEmpty);
  });

  for (final (name, headers) in <(String, Map<String, Object>)>[
    ('no credential', {}),
    ('Basic credentials', {'authorization': 'Basic dXNlcjpwYXNz'}),
    ('a Bearer credential that is not a JWT or a key', {'authorization': 'Bearer x'}),
  ]) {
    test('a request with $name is anonymous, with all challenges', () async {
      final outcome = await anyOf.authenticate(request(headers), 'd');
      expect((outcome as Anonymous).challenges, ['Bearer', 'ApiKey header="x-api-key"']);
    });
  }

  test('any text in x-api-key is a credential that the key authenticator recognises', () {
    expect(anyOf.recognises(request({'x-api-key': 'anything'})), isTrue);
  });
}
