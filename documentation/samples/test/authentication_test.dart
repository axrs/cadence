import 'package:cadence/cadence.dart';
import 'package:cadence_auth/cadence_auth.dart';
import 'package:cadence_auth/testing.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_doc_samples/guides/authentication.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:test/test.dart';

// #docregion test
void main() {
  final issuer = MkIssuer(audience: 'https://api.club.example');
  final app = MkApp<ClubDeps>(
    routes: clubRoutes,
    dependencies: (members: {'usr_ana': const Member('Ana', 'gold')}),
    authenticator: Oidc.forTest(issuer, resolveUser: resolveMember),
    work: const UnitOfWork.none(reason: 'the members are in memory'),
  );

  MkRequest me(String token) => MkRequest.get('/me').bearer(token);

  test('a token with the scope gives the member of its subject', () async {
    final res = await app.send(me(issuer.token(sub: 'usr_ana', scopes: {'profile:read'})));
    expect(res, allOf(hasStatus(200), hasData({'name': 'Ana', 'plan': 'gold'})));
  });

  test('no token gives 401 with a challenge', () async {
    final res = await app.send(MkRequest.get('/me'));
    expect(res, allOf(hasProblem(status: 401), hasIssue(code: 'cadence.authentication_required')));
    expect(res, hasHeader('www-authenticate', [startsWith('Bearer')]));
  });

  test('an expired token gives 401, and a token without the scope gives 403', () async {
    final expired = issuer.token(sub: 'usr_ana', scopes: {'profile:read'}, expiresIn: const Duration(minutes: -5));
    expect(await app.send(me(expired)), hasIssue(code: 'cadence.authentication_invalid'));
    expect(await app.send(me(issuer.token(sub: 'usr_ana'))), hasIssue(code: 'cadence.insufficient_scope'));
  });

  test('a valid token of a subject with no member gives 403', () async {
    final res = await app.send(me(issuer.token(sub: 'usr_bob', scopes: {'profile:read'})));
    expect(res, allOf(hasProblem(status: 403), hasIssue(code: 'cadence.identity_unresolvable')));
  });

  discoveryTest();
}
// #enddocregion test

// The discovery of the server authenticator runs on the local issuer, with no network.
void discoveryTest() => test('the server authenticator reads the discovery document of the issuer', () async {
  final local = LocalIssuer(audience: 'https://api.club.example');
  expect(await serverAuthenticator(Uri.parse(local.issuer), fetch: local.fetch), isA<Pass<Object?>>());
  expect(await serverAuthenticator(Uri.parse('${local.issuer}/other'), fetch: local.fetch), isA<Fail<Object?>>());
});
