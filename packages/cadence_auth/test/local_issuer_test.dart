import 'package:cadence/cadence.dart';
import 'package:cadence_auth/cadence_auth.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_test/auth.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:test/test.dart';

RawRequest request(String token) => RawRequest(
  method: HttpMethod.get,
  uri: Uri.parse('/me'),
  headers: Headers.of({'authorization': 'Bearer $token'}),
  body: RequestBody.empty(),
  meta: const RequestMeta(requestId: RequestId('req_1'), source: 'test'),
);

void main() {
  final now = DateTime.utc(2026, 12, 8, 12);

  test('a token of the issuer gives the identity with the scopes and the tenant', () async {
    final issuer = MkIssuer(audience: 'shop-api', clock: MkClock(now));
    final token = issuer.token(sub: 'stf_1', scopes: {'refunds:write'}, tenant: 't_42');
    final outcome = await Oidc.forTest<String>(issuer).authenticate(request(token), 'd');
    final identity = (outcome as Authenticated).identity;
    expect((identity.subject, identity.issuer, identity.tenant), ('stf_1', 'https://issuer.mk.test', 't_42'));
    expect(identity.scopes, {'refunds:write'});
    expect(identity.authenticatedAt, now);
  });

  test('an expired token is refused with the reason expired', () async {
    final issuer = MkIssuer(audience: 'shop-api', clock: MkClock(now));
    final token = issuer.token(sub: 'stf_1', expiresIn: -const Duration(minutes: 5));
    final outcome = await Oidc.forTest<String>(issuer).authenticate(request(token), 'd');
    expect(((outcome as Refused).issues.single.kind as AuthenticationInvalid).reason, 'expired');
  });

  test('discovery works with the documents of the issuer', () async {
    final issuer = LocalIssuer(audience: 'shop-api', clock: MkClock(now));
    final discovered = await Oidc.discover<String>(
      issuer: Uri.parse(issuer.issuer),
      audience: 'shop-api',
      fetch: issuer.fetch,
      clock: MkClock(now),
    );
    final authenticator = discovered.valueOrNull!;
    expect(authenticator.rules.algorithms, {JwsAlgorithm.edDsa});
    expect(await authenticator.authenticate(request(issuer.token(sub: 'stf_1')), 'd'), isA<Authenticated>());
  });

  test('a seed gives the same key, and thus the tokens stay valid', () async {
    final seed = List.generate(32, (i) => i);
    final first = LocalIssuer(audience: 'shop-api', seed: seed, clock: MkClock(now));
    final second = LocalIssuer(audience: 'shop-api', seed: seed, clock: MkClock(now));
    expect(second.key.jwks, first.key.jwks);
    final outcome = await Oidc.forTest<String>(second).authenticate(request(first.token(sub: 'stf_1')), 'd');
    expect(outcome, isA<Authenticated>());
  });

  test('a claim with null is not in the token', () async {
    final issuer = MkIssuer(audience: 'shop-api', clock: MkClock(now));
    final token = issuer.token(sub: 'stf_1', claims: {'auth_time': null, 'role': 'admin'});
    final identity = (await Oidc.forTest<String>(issuer).authenticate(request(token), 'd') as Authenticated).identity;
    expect((identity.authenticatedAt, identity.claims['role']), (null, 'admin'));
  });
}
