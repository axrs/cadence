import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_lambda/cadence_lambda.dart';
import 'package:cadence_lambda/src/gateway_claims_authenticator.dart' show claimValues;
import 'package:test/test.dart';

import 'api_gateway_v1_format_test.dart' show v1Event;
import 'api_gateway_v2_format_test.dart' show invocation, v2Event;

RawRequest decode(Map<String, Object?> event) {
  final format = EventFormats.auto().of(event)!;
  return (format.decode(invocation, event) as Pass<RawRequest>).value;
}

Future<Identity?> identityOf(GatewayClaimsAuthenticator<Object?> auth, RawRequest request) async =>
    switch (await auth.authenticate(request, null)) {
      Authenticated(:final identity) => identity,
      Anonymous() || Refused() => null,
    };

/// The parts of an identity that the test compares.
Map<String, Object?> partsOf(Identity identity) => {
  'subject': identity.subject,
  'issuer': identity.issuer,
  'kind': identity.kind,
  'scopes': identity.scopes,
  'tenant': identity.tenant,
  'authenticatedAt': identity.authenticatedAt,
};

const _issuer = 'https://cognito-idp.us-east-1.amazonaws.com/us-east-1_abc';

/// Answers `204` to a caller with the scope `products:read`.
final class _Read extends ActionHandler<Object?> {
  _Read(Object? _);

  @override
  Future<Reply> handle(Object? incoming, RequestContext ctx) async => const Reply.noContent();
}

App<Object?, Object?> securedApp() => App.build<Object?, Object?>(
  routes: [
    Route<Object?, Object?>.of(
      Endpoint<Object?>(
        name: 'Read',
        method: HttpMethod.get,
        path: '/echo/:name',
        incoming: RequestContract<Object?>(name: 'IncomingRead', read: (r) => r.build(() => null)),
        authentication: .required,
        access: const Access(scopes: {'products:read'}),
        responses: const {204: ResponseSpec.empty()},
      ),
      _Read.new,
    ),
  ],
  root: null,
  work: const UnitOfWork.none(reason: 'a test of the authenticator'),
  authenticator: const GatewayClaimsAuthenticator<Object?>(),
  observability: Observability(logs: LogPolicy.json(write: (_) {}, summary: false)),
).valueOrNull!;

void main() {
  const auth = GatewayClaimsAuthenticator<Object?>(tenantClaim: 'custom:tenant');

  test('claims of a v1 Cognito, a v1 JWT and a v2 JWT authorizer give the same identity', () async {
    final cognito = await identityOf(
      auth,
      decode(
        v1Event(
          authorizer: {
            'claims': {
              'sub': 'user-1',
              'iss': _issuer,
              'scope': 'products:read',
              'cognito:groups': 'staff,admin',
              'custom:tenant': 'shop-1',
              'auth_time': '1583348638',
            },
          },
        ),
      ),
    );
    final v1Jwt = await identityOf(
      auth,
      decode(
        v1Event(
          authorizer: {
            'jwt': {
              'claims': {
                'sub': 'user-1',
                'iss': _issuer,
                'scope': 'products:read',
                'cognito:groups': '[staff admin]',
                'custom:tenant': 'shop-1',
                'auth_time': '1583348638',
              },
            },
          },
        ),
      ),
    );
    final v2Jwt = await identityOf(
      auth,
      decode(
        v2Event(
          authorizer: {
            'jwt': {
              'claims': {
                'sub': 'user-1',
                'iss': _issuer,
                'scope': 'products:read',
                'cognito:groups': '[staff admin]',
                'custom:tenant': 'shop-1',
                'auth_time': '1583348638',
              },
              'scopes': ['products:read'],
            },
          },
        ),
      ),
    );
    final expected = {
      'subject': 'user-1',
      'issuer': _issuer,
      'kind': CredentialKind.user,
      'scopes': {'products:read', 'staff', 'admin'},
      'tenant': 'shop-1',
      'authenticatedAt': DateTime.utc(2020, 3, 4, 19, 3, 58),
    };
    expect(partsOf(cognito!), expected);
    expect(partsOf(v1Jwt!), expected);
    expect(partsOf(v2Jwt!), expected);
    expect(v2Jwt.claims['custom:tenant'], 'shop-1');
  });

  test('a client credentials token is a machine, and claims with no iss have the default issuer', () async {
    final identity = await identityOf(
      auth,
      decode(
        v2Event(
          authorizer: {
            'jwt': {
              'claims': {'sub': 'client-1', 'client_id': 'client-1', 'scope': 'jobs:run'},
            },
          },
        ),
      ),
    );
    expect(identity!.kind, CredentialKind.machine);
    expect(identity.issuer, GatewayClaimsAuthenticator.defaultIssuer);
    expect(identity.scopes, {'jobs:run'});
  });

  test('an auth_time out of the range of a date gives no time, and does not throw', () async {
    final identity = await identityOf(
      auth,
      decode(
        v2Event(
          authorizer: {
            'jwt': {
              'claims': {'sub': 'usr_1', 'auth_time': '99999999999999'},
            },
          },
        ),
      ),
    );
    expect(identity!.authenticatedAt, isNull);
  });

  test('a request with no claims, or not from Lambda, is anonymous', () async {
    expect(await auth.authenticate(decode(v2Event()), null), isA<Anonymous>());
    final request = decode(
      v2Event(
        authorizer: {
          'jwt': {
            'claims': {'sub': 'user-1'},
          },
        },
      ),
    );
    final shelf = request.copyWith(
      meta: const RequestMeta(requestId: RequestId('req_1'), source: 'shelf'),
    );
    expect(await auth.authenticate(shelf, null), isA<Anonymous>());
  });

  test('resolveUser gives the user, and a subject with no user is refused', () async {
    final request = decode(
      v2Event(
        authorizer: {
          'jwt': {
            'claims': {'sub': 'user-1'},
          },
        },
      ),
    );
    final found = GatewayClaimsAuthenticator<Map<String, String>>(
      resolveUser: (subject, users) async => Pass(users[subject]),
    );
    final outcome = await found.authenticate(request, {'user-1': 'Ann'});
    expect((outcome as Authenticated).identity.user, 'Ann');
    final refused = await found.authenticate(request, const {});
    expect((refused as Refused).issues.single.kind, isA<IdentityUnresolvable>());
  });

  test('claimValues reads a list, a text with spaces or commas, and the form [a b]', () {
    expect(claimValues(['a', 'b']), {'a', 'b'});
    expect(claimValues('a b'), {'a', 'b'});
    expect(claimValues('a,b'), {'a', 'b'});
    expect(claimValues('[a b]'), {'a', 'b'});
    expect(claimValues(null), isEmpty);
  });

  test('through the app: no claims give 401, a missing scope gives 403, the scope gives 204', () async {
    Future<Object?> status(Map<String, Object?>? claims) async {
      final reply = await LambdaRuntime.answer(
        securedApp(),
        EventFormats.auto(),
        Invocation(
          requestId: 'inv_1',
          deadline: DateTime.utc(2030),
          functionArn: 'arn:test',
          payload: v2Event(
            query: '',
            authorizer: claims == null
                ? null
                : {
                    'jwt': {'claims': claims},
                  },
          ),
        ),
      );
      return (((reply as Pass<LambdaReply>).value as BufferedReply).payload! as Map<String, Object?>)['statusCode'];
    }

    expect(await status(null), 401);
    expect(await status({'sub': 'user-1', 'scope': 'other'}), 403);
    expect(await status({'sub': 'user-1', 'scope': 'products:read'}), 204);
  });
}
