import 'package:cadence/cadence.dart';
import 'package:cadence_auth/cadence_auth.dart';
import 'package:cadence_auth/testing.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:test/test.dart';

final getMe = Endpoint<String>(
  name: 'GetMe',
  method: HttpMethod.get,
  path: '/me',
  incoming: RequestContract<String>(name: 'IncomingMe', read: (r) => r.build(() => '')),
  authentication: Authentication.required,
  access: const Access(scopes: {'me:read'}),
  responses: const {204: ResponseSpec.empty()},
);

final class NoContent extends ActionHandler<String> {
  const NoContent();

  @override
  Future<Reply> handle(String incoming, RequestContext ctx) async => const Reply.noContent();
}

/// An authenticator with a bug: it accepts each bearer token, and does not verify it.
final class TrustingAuthenticator implements Authenticator<String> {
  @override
  Future<AuthOutcome> authenticate(RawRequest request, String dependencies) async =>
      request.header('authorization') == null
      ? const Anonymous()
      : const Authenticated(Identity(subject: 'x', issuer: 'x', kind: CredentialKind.user, scopes: {'me:read'}));
}

MkApp<String> appWith(Authenticator<String> authenticator) => MkApp<String>(
  routes: [Route.of(getMe, (_) => const NoContent())],
  dependencies: 'deps',
  authenticator: authenticator,
);

void main() {
  test('an app with Oidc.forTest refuses each attack', () async {
    final issuer = MkIssuer(audience: 'shop-api');
    await expectJwtHardening(
      appWith(Oidc.forTest(issuer)),
      issuer,
      request: MkRequest.get('/me'),
      scopes: {'me:read'},
    );
  });

  test('an authenticator that does not verify the token fails the helper', () async {
    final issuer = MkIssuer(audience: 'shop-api');
    await expectLater(
      expectJwtHardening(appWith(TrustingAuthenticator()), issuer, request: MkRequest.get('/me')),
      throwsA(isA<TestFailure>()),
    );
  });

  test('an app that refuses the correct token fails the helper', () async {
    final issuer = MkIssuer(audience: 'shop-api');
    final other = MkIssuer(audience: 'shop-api');
    await expectLater(
      expectJwtHardening(appWith(Oidc.forTest(other)), issuer, request: MkRequest.get('/me')),
      throwsA(isA<TestFailure>()),
    );
  });
}
