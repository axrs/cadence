import 'dart:convert';
import 'dart:io';

import 'package:cadence/cadence.dart';
import 'package:cadence_auth/cadence_auth.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_test/auth.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:test/test.dart';

import 'support/test_keys.dart';

/// The claims of sample tokens of each provider. The times are fixed, so the tests use a fixed clock.
final fixtures = jsonDecode(File('test/fixtures/provider_tokens.json').readAsStringSync()) as Map<String, Object?>;

Map<String, Object?> fixture(String name) => fixtures[name]! as Map<String, Object?>;

/// The time of the sample tokens, 30 minutes after `iat`.
final sampleTime = DateTime.utc(2026, 12, 8, 12, 30);

RawRequest request(String token) => RawRequest(
  method: HttpMethod.get,
  uri: Uri.parse('/me'),
  headers: Headers.of({'authorization': 'Bearer $token'}),
  body: RequestBody.empty(),
  meta: const RequestMeta(requestId: RequestId('req_1'), source: 'test'),
);

/// A fetch that gives the key set of [key] at [location], and `404` for the other locations.
JwksFetch keysAt(String location, TestKey key) =>
    (uri) async => '$uri' == location
    ? Pass(
        JwksResponse({
          'keys': [key.jwk],
        }),
      )
    : Fail(Issues.single(const UpstreamFailed('jwks', upstreamStatus: 404)));

String? reasonOf(AuthOutcome outcome) => switch (outcome) {
  Refused(:final issues) => (issues.single.kind as AuthenticationInvalid).reason,
  Anonymous() || Authenticated() => null,
};

final getMe = Endpoint<String>(
  name: 'GetMe',
  method: HttpMethod.get,
  path: '/me',
  incoming: RequestContract<String>(name: 'IncomingMe', read: (r) => r.build(() => '')),
  authentication: .required,
  responses: const {204: ResponseSpec.empty()},
);

final class NoContent extends ActionHandler<String> {
  const NoContent();

  @override
  Future<Reply> handle(String incoming, RequestContext ctx) async => const Reply.noContent();
}

MkApp<String> appWith(Authenticator<String> authenticator) => MkApp<String>(
  routes: [Route.of(getMe, (_) => const NoContent())],
  deps: 'deps',
  authenticator: authenticator,
);

void main() {
  late TestKey rsa;
  setUpAll(() => rsa = TestKey.rsa(.rs256, kid: 'cognito-1'));

  group('Cognito', () {
    const jwks = 'https://cognito-idp.ap-southeast-2.amazonaws.com/ap-southeast-2_example/.well-known/jwks.json';

    Cognito<String> cognito({CognitoTokenUse tokenUse = .access, bool groupsAsScopes = false}) => Cognito<String>(
      region: 'ap-southeast-2',
      userPoolId: 'ap-southeast-2_example',
      clientIds: {'other-client', '1example23456789'},
      tokenUse: tokenUse,
      groupsAsScopes: groupsAsScopes,
      fetch: keysAt(jwks, rsa),
      clock: MkClock(sampleTime),
    );

    test('the sample access token gives the identity, with no groups as scopes', () async {
      final token = rsa.token(fixture('cognito_access'));
      final identity = (await cognito().authenticate(request(token), 'd') as Authenticated).identity;
      expect(identity.subject, 'aaaaaaaa-bbbb-cccc-dddd-example');
      expect(identity.issuer, Cognito.issuerOf('ap-southeast-2', 'ap-southeast-2_example'));
      expect(identity.scopes, contains('openid'));
      expect(identity.scopes, isNot(contains('admin')));
      expect(identity.authenticatedAt, DateTime.utc(2026, 12, 8, 12));
    });

    test('with groupsAsScopes, the groups of the sample access token are scopes', () async {
      final token = rsa.token(fixture('cognito_access'));
      final grouped = await cognito(groupsAsScopes: true).authenticate(request(token), 'd');
      expect((grouped as Authenticated).identity.scopes, containsAll(['admin', 'staff', 'openid']));
    });

    test('the sample ID token passes only when the preset accepts ID tokens', () async {
      final token = rsa.token(fixture('cognito_id'));
      expect(reasonOf(await cognito().authenticate(request(token), 'd')), 'audience');
      expect(await cognito(tokenUse: .id).authenticate(request(token), 'd'), isA<Authenticated>());
      final access = rsa.token(fixture('cognito_access'));
      expect(reasonOf(await cognito(tokenUse: .id).authenticate(request(access), 'd')), 'audience');
    });

    test('an access token with the token_use of an ID token is token_type', () async {
      final token = rsa.token({...fixture('cognito_access'), 'token_use': 'id'});
      expect(reasonOf(await cognito().authenticate(request(token), 'd')), 'token_type');
    });

    test('a client id that is not in clientIds, or no client ids, is audience', () async {
      final token = rsa.token({...fixture('cognito_access'), 'client_id': 'stranger'});
      expect(reasonOf(await cognito().authenticate(request(token), 'd')), 'audience');
      final none = Cognito<String>(
        region: 'ap-southeast-2',
        userPoolId: 'ap-southeast-2_example',
        clientIds: const {},
        fetch: keysAt(jwks, rsa),
        clock: MkClock(sampleTime),
      );
      expect(reasonOf(await none.authenticate(request(rsa.token(fixture('cognito_access'))), 'd')), 'audience');
    });

    test('the preset refuses the classic attacks', () async {
      final issuer = MkIssuer(
        audience: '1example23456789',
        issuer: Cognito.issuerOf('ap-southeast-2', 'ap-southeast-2_example'),
        algorithm: .rs256,
      );
      final preset = Cognito<String>(
        region: 'ap-southeast-2',
        userPoolId: 'ap-southeast-2_example',
        clientIds: {'1example23456789'},
        fetch: issuer.fetch,
      );
      await expectJwtHardening(
        appWith(preset),
        issuer,
        request: MkRequest.get('/me'),
        claims: {'aud': null, 'client_id': '1example23456789', 'token_use': 'access'},
        audienceClaim: 'client_id',
      );
    });
  });

  group('Auth0', () {
    const jwks = 'https://shop.au.auth0.com/.well-known/jwks.json';

    Auth0<String> auth0() => Auth0<String>(
      domain: 'shop.au.auth0.com',
      audience: 'https://api.shop.example',
      fetch: keysAt(jwks, rsa),
      clock: MkClock(sampleTime),
    );

    test('the sample user token gives the scopes and the permissions', () async {
      final identity =
          (await auth0().authenticate(request(rsa.token(fixture('auth0_access'))), 'd') as Authenticated).identity;
      expect(
        (identity.subject, identity.issuer, identity.kind),
        (
          'auth0|5f7c8ec7c33c6c004bbafe82',
          'https://shop.au.auth0.com/',
          CredentialKind.user,
        ),
      );
      expect(identity.scopes, {'openid', 'profile', 'email', 'refunds:write', 'orders:read'});
    });

    test('the sample client credentials token is a machine', () async {
      final outcome = await auth0().authenticate(request(rsa.token(fixture('auth0_machine'))), 'd');
      expect((outcome as Authenticated).identity.kind, CredentialKind.machine);
    });

    test('the issuer needs the trailing slash of Auth0', () async {
      final token = rsa.token({...fixture('auth0_access'), 'iss': 'https://shop.au.auth0.com'});
      expect(reasonOf(await auth0().authenticate(request(token), 'd')), 'issuer');
    });

    test('the preset refuses the classic attacks', () async {
      final issuer = MkIssuer(
        audience: 'https://api.shop.example',
        issuer: 'https://shop.au.auth0.com/',
        algorithm: .rs256,
      );
      final preset = Auth0<String>(
        domain: 'shop.au.auth0.com',
        audience: 'https://api.shop.example',
        fetch: issuer.fetch,
      );
      await expectJwtHardening(appWith(preset), issuer, request: MkRequest.get('/me'));
    });
  });

  group('Firebase', () {
    Firebase<String> firebase() => Firebase<String>(
      projectId: 'shop-prod',
      fetch: keysAt('${Firebase.keys}', rsa),
      clock: MkClock(sampleTime),
    );

    test('the sample ID token gives the uid and the time of the sign-in', () async {
      final identity =
          (await firebase().authenticate(request(rsa.token(fixture('firebase_id'))), 'd') as Authenticated).identity;
      expect((identity.subject, identity.issuer), ('Vq3Example0uid', 'https://securetoken.google.com/shop-prod'));
      expect(identity.authenticatedAt, DateTime.utc(2026, 12, 8, 12));
    });

    test('an auth_time in the future and a token of an other project are refused', () async {
      final future = rsa.token({...fixture('firebase_id'), 'auth_time': 1796731200 + 7200});
      expect(reasonOf(await firebase().authenticate(request(future), 'd')), 'not_yet_valid');
      final other = rsa.token({...fixture('firebase_id'), 'aud': 'shop-dev'});
      expect(reasonOf(await firebase().authenticate(request(other), 'd')), 'audience');
    });

    test('the preset refuses the classic attacks', () async {
      final issuer = MkIssuer(
        audience: 'shop-prod',
        issuer: 'https://securetoken.google.com/shop-prod',
        algorithm: .rs256,
      );
      // The keys of Firebase are not below the issuer, so the fetch gives the keys of the issuer at that location.
      final preset = Firebase<String>(
        projectId: 'shop-prod',
        fetch: (uri) => issuer.fetch(uri == Firebase.keys ? issuer.jwksUri : uri),
      );
      await expectJwtHardening(appWith(preset), issuer, request: MkRequest.get('/me'));
    });
  });

  group('EntraId', () {
    const tenant = '9188040d-6c67-4c5b-b112-36a304b66dad';
    const keys = 'https://login.microsoftonline.com/$tenant/discovery/v2.0/keys';

    EntraId<String> entra({bool rolesAsScopes = false}) => EntraId<String>(
      tenantId: tenant,
      audience: 'api://shop',
      otherAudiences: {'6e74172b-be56-4843-9ff4-e66a39bb12e3'},
      rolesAsScopes: rolesAsScopes,
      fetch: keysAt(keys, rsa),
      clock: MkClock(sampleTime),
    );

    test('the sample user token gives the delegated scopes, and the roles if you ask', () async {
      final token = rsa.token(fixture('entra_user'));
      final identity = (await entra().authenticate(request(token), 'd') as Authenticated).identity;
      expect((identity.kind, identity.claims['oid']), (CredentialKind.user, '690222be-ff1a-4d56-abd1-7e4f7d38e474'));
      expect(identity.scopes, {'orders.read', 'refunds.write'});
      final roles = (await entra(rolesAsScopes: true).authenticate(request(token), 'd') as Authenticated).identity;
      expect(roles.scopes, {'orders.read', 'refunds.write', 'Catalog.Admin'});
    });

    test('the sample app token is a machine, with its audience in otherAudiences', () async {
      final outcome = await entra(rolesAsScopes: true).authenticate(request(rsa.token(fixture('entra_app'))), 'd');
      final identity = (outcome as Authenticated).identity;
      expect(identity.kind, CredentialKind.machine);
      expect(identity.scopes, {'Orders.Read.All'});
    });

    test('a token of an other tenant or a v1 issuer is refused', () async {
      final other = rsa.token({...fixture('entra_user'), 'iss': 'https://login.microsoftonline.com/other/v2.0'});
      expect(reasonOf(await entra().authenticate(request(other), 'd')), 'issuer');
      final v1 = rsa.token({...fixture('entra_user'), 'iss': 'https://sts.windows.net/$tenant/'});
      expect(reasonOf(await entra().authenticate(request(v1), 'd')), 'issuer');
    });

    test('the preset refuses the classic attacks', () async {
      final issuer = MkIssuer(
        audience: 'api://shop',
        issuer: 'https://login.microsoftonline.com/$tenant/v2.0',
        algorithm: .rs256,
      );
      final preset = EntraId<String>(
        tenantId: tenant,
        audience: 'api://shop',
        fetch: (uri) => issuer.fetch('$uri' == keys ? issuer.jwksUri : uri),
      );
      await expectJwtHardening(appWith(preset), issuer, request: MkRequest.get('/me'));
    });
  });
}
