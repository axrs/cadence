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

  ApiKeyAuthenticator<String> authenticator({String? environment}) => ApiKeyAuthenticator<String>(
    lookup: (keyId, deps) async => Pass(store[keyId]),
    touch: (keyId, at, deps) async => touches.add((keyId, at)),
    environment: environment,
    clock: clock,
  );

  ApiKey add({String owner = 'acct_1', Set<String> scopes = const {}, DateTime? expiresAt}) {
    final issued = issuer.issue(owner: owner, scopes: scopes, expiresAt: expiresAt);
    store[issued.key.keyId] = issued.stored;
    return issued.key;
  }

  test('the issuer makes a key in the format, and keeps only the hash of the secret', () {
    final (:key, :stored) = issuer.issue(owner: 'acct_1', scopes: {'orders:read'});
    expect('$key', matches(RegExp(r'^sk_live_[0-9a-z]{20}_[0-9A-Za-z]{43}$')));
    expect(ApiKey.parse('$key')?.secret, key.secret);
    expect((stored.keyId, stored.owner, stored.createdAt), (key.keyId, 'acct_1', now));
    expect(stored.scopes, {'orders:read'});
    expect(stored.secretHash, ApiKey.hashOf(key.secret));
    expect('$stored', isNot(contains(key.secret)));
  });

  test('ApiKey.parse refuses a text that is not a key', () {
    for (final text in [
      '',
      'sk_live',
      'pk_live_abcdefgh_${'a' * 32}',
      'sk_live_abcdefgh_short',
      'sk_LIVE_abcdefgh_${'a' * 32}',
    ]) {
      expect(ApiKey.parse(text), isNull, reason: text);
    }
  });

  test('a correct key in x-api-key or in Bearer gives the identity of the key', () async {
    final key = add(scopes: {'orders:read'});
    for (final headers in [
      {'x-api-key': '$key'},
      {'authorization': 'Bearer $key'},
    ]) {
      final identity = (await authenticator().authenticate(request(headers), 'd') as Authenticated).identity;
      expect(
        (identity.subject, identity.kind, identity.issuer),
        ('key:${key.keyId}', CredentialKind.apiKey, 'api_key'),
      );
      expect(identity.scopes, {'orders:read'});
      expect(identity.claims, {'keyId': key.keyId, 'owner': 'acct_1'});
    }
  });

  test('a request with no key, or with a JWT, is anonymous with a challenge', () async {
    for (final headers in [
      <String, Object>{},
      {'authorization': 'Bearer eyJhbGciOi.x.y'},
    ]) {
      final outcome = await authenticator().authenticate(request(headers), 'd');
      expect((outcome as Anonymous).challenges, ['ApiKey header="x-api-key"']);
    }
  });

  test('each bad key is the same 401, and only the reason differs', () async {
    final key = add();
    final expired = add(expiresAt: now);
    final test = ApiKeyIssuer(environment: 'test', random: Random(3)).issue(owner: 'acct_1');
    store[test.key.keyId] = test.stored;
    final cases = {
      'sk_live': 'malformed',
      'sk_live_${'0' * 20}_${'A' * 43}': 'unknown_key',
      'sk_live_${key.keyId}_${'A' * 43}': 'secret',
      'sk_test_${key.keyId}_${key.secret}': 'environment',
      '$expired': 'expired',
    };
    for (final MapEntry(key: text, value: reason) in cases.entries) {
      final outcome = await authenticator().authenticate(request({'x-api-key': text}), 'd');
      expect(reasonOf(outcome), reason, reason: text);
      expect((outcome as Refused).issues.single.code, 'cadence.authentication_invalid');
    }
    expect(
      reasonOf(await authenticator(environment: 'live').authenticate(request({'x-api-key': '${test.key}'}), 'd')),
      'environment',
    );
    expect(reasonOf(await authenticator().authenticate(request({'x-api-key': '${test.key}'}), 'd')), isNull);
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
    for (var i = 0; i < 3; i++) {
      await auth.authenticate(request({'x-api-key': '$key'}), 'd');
      clock.advance(const Duration(seconds: 20));
    }
    expect(touches, [(key.keyId, now)]);
    await auth.authenticate(request({'x-api-key': '$key'}), 'd');
    expect(touches.last, (key.keyId, now.add(const Duration(minutes: 1))));
  });
}
