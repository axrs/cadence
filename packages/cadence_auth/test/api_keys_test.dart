import 'dart:math';

import 'package:cadence/cadence.dart';
import 'package:cadence_auth/cadence_auth.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:test/test.dart';

final now = DateTime.utc(2026, 12, 8, 12);

RawRequest request(Map<String, Object> headers) => RawRequest(
  method: HttpMethod.get,
  uri: Uri.parse('/orders'),
  headers: Headers.of(headers),
  body: RequestBody.empty(),
  meta: const RequestMeta(requestId: RequestId('req_1'), source: 'test'),
);

String? reasonOf(AuthOutcome outcome) => switch (outcome) {
  Refused(:final issues) => (issues.single.kind as AuthenticationInvalid).reason,
  Anonymous() || Authenticated() => null,
};

/// The two places of an API key in a request: the header x-api-key, and a Bearer credential.
final _keyPlaces = <(String, Map<String, Object> Function(ApiKey))>[
  ('x-api-key', (key) => {'x-api-key': '$key'}),
  ('Bearer', (key) => {'authorization': 'Bearer $key'}),
];

void main() {
  late MkClock clock;
  late ApiKeyIssuer issuer;
  late Map<String, StoredApiKey> store;
  late List<(String, DateTime)> touches;

  setUp(() {
    clock = MkClock(now);
    issuer = ApiKeyIssuer(clock: clock, random: Random(7));
    store = {};
    touches = [];
  });

  ApiKeyAuthenticator<String> authenticator({String? environment, bool Function()? writes}) =>
      ApiKeyAuthenticator<String>(
        lookup: (keyId, deps) async => Pass(store[keyId]),
        touch: (keyId, at, deps) async {
          touches.add((keyId, at));
          return (writes?.call() ?? true) ? Checked.ok : Fail(Issues.single(const Unavailable()));
        },
        environment: environment,
        clock: clock,
      );

  ApiKey add({String owner = 'acct_1', Set<String> scopes = const {}, DateTime? expiresAt}) {
    final issued = issuer.issue(owner: owner, scopes: scopes, expiresAt: expiresAt);
    store[issued.key.keyId] = issued.stored;
    return issued.key;
  }

  test('the issuer makes a key in the format', () {
    final (:key, :stored) = issuer.issue(owner: 'acct_1', scopes: {'orders:read'});
    expect('$key', matches(RegExp(r'^sk_live_[0-9a-z]{20}_[0-9A-Za-z]{43}$')));
    expect(ApiKey.tryParse('$key')?.secret, key.secret);
  });

  test('the issuer keeps only the hash of the secret, with the owner, the time and the scopes', () {
    final (:key, :stored) = issuer.issue(owner: 'acct_1', scopes: {'orders:read'});
    expect((stored.keyId, stored.owner, stored.createdAt), (key.keyId, 'acct_1', now));
    expect(stored.scopes, {'orders:read'});
    expect(stored.secretHash, ApiKey.hashOf(key.secret));
    expect('$stored', isNot(contains(key.secret)));
  });

  for (final text in [
    '',
    'sk_live',
    'pk_live_abcdefgh_${'a' * 32}',
    'sk_live_abcdefgh_short',
    'sk_LIVE_abcdefgh_${'a' * 32}',
  ]) {
    test('ApiKey.tryParse refuses "$text", which is not a key', () {
      expect(ApiKey.tryParse(text), isNull);
    });
  }

  for (final (place, headersOf) in _keyPlaces) {
    test('a correct key in $place gives the identity of the key', () async {
      final key = add(scopes: {'orders:read'});
      final identity = (await authenticator().authenticate(request(headersOf(key)), 'd') as Authenticated).identity;
      expect(
        (identity.subject, identity.kind, identity.issuer),
        ('key:${key.keyId}', CredentialKind.apiKey, 'api_key'),
      );
      expect(identity.scopes, {'orders:read'});
      expect(identity.claims, {'keyId': key.keyId, 'owner': 'acct_1'});
    });
  }

  for (final (name, headers) in <(String, Map<String, Object>)>[
    ('no key', {}),
    ('a JWT', {'authorization': 'Bearer eyJhbGciOi.x.y'}),
  ]) {
    test('a request with $name is anonymous with a challenge', () async {
      final outcome = await authenticator().authenticate(request(headers), 'd');
      expect((outcome as Anonymous).challenges, ['ApiKey header="x-api-key"']);
    });
  }

  for (final (reason, textOf) in <(String, String Function(ApiKey key, ApiKey expired))>[
    ('malformed', (_, _) => 'sk_live'),
    ('unknown_key', (_, _) => 'sk_live_${'0' * 20}_${'A' * 43}'),
    ('secret', (key, _) => 'sk_live_${key.keyId}_${'A' * 43}'),
    ('environment', (key, _) => 'sk_test_${key.keyId}_${key.secret}'),
    ('expired', (_, expired) => '$expired'),
  ]) {
    test('a bad key with the reason $reason is the same 401 as each other bad key', () async {
      final text = textOf(add(), add(expiresAt: now));
      final outcome = await authenticator().authenticate(request({'x-api-key': text}), 'd');
      expect(reasonOf(outcome), reason);
      expect((outcome as Refused).issues.single.code, 'cadence.authentication_invalid');
    });
  }

  group('a key of the environment test', () {
    late ApiKey testKey;
    setUp(() {
      final issued = ApiKeyIssuer(environment: 'test', random: Random(3)).issue(owner: 'acct_1');
      store[issued.key.keyId] = issued.stored;
      testKey = issued.key;
    });

    test('is refused by an authenticator of the environment live', () async {
      final outcome = await authenticator(environment: 'live').authenticate(request({'x-api-key': '$testKey'}), 'd');
      expect(reasonOf(outcome), 'environment');
    });

    test('passes an authenticator with no environment', () async {
      expect(reasonOf(await authenticator().authenticate(request({'x-api-key': '$testKey'}), 'd')), isNull);
    });
  });

  test('two keys in one request are malformed', () async {
    final key = add();
    final outcome = await authenticator().authenticate(
      request({
        'x-api-key': ['$key', '$key'],
      }),
      'd',
    );
    expect(reasonOf(outcome), 'malformed');
  });

  test('a failed lookup gives its issues', () async {
    final failing = ApiKeyAuthenticator<String>(
      lookup: (_, _) async => Fail(Issues.single(const Unavailable())),
    );
    final outcome = await failing.authenticate(request({'x-api-key': 'sk_live_${'0' * 20}_${'A' * 43}'}), 'd');
    expect((outcome as Refused).issues.single.code, 'cadence.unavailable');
  });

  test('the last use is written at most one time each minute for each key', () async {
    final key = add();
    final auth = authenticator();
    await Future.forEach([1, 2, 3], (_) async {
      await auth.authenticate(request({'x-api-key': '$key'}), 'd');
      clock.advance(const Duration(seconds: 20));
    });
    expect(touches, [(key.keyId, now)]);
    await auth.authenticate(request({'x-api-key': '$key'}), 'd');
    expect(touches.last, (key.keyId, now.add(const Duration(minutes: 1))));
  });

  test('a failed write keeps the identity, gives a warning, and the next request writes again', () async {
    final key = add();
    var writes = false;
    final auth = authenticator(writes: () => writes);
    final failed = await auth.authenticate(request({'x-api-key': '$key'}), 'd');
    expect(failed, isA<Authenticated>().having((a) => a.warnings, 'warnings', isNotNull));
    writes = true;
    final passed = await auth.authenticate(request({'x-api-key': '$key'}), 'd');
    expect(passed, isA<Authenticated>().having((a) => a.warnings, 'warnings', isNull));
    expect(touches, [(key.keyId, now), (key.keyId, now)]);
  });
}
