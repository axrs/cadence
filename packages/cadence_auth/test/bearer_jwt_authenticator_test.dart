import 'package:cadence/cadence.dart';
import 'package:cadence_auth/cadence_auth.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:test/test.dart';

import 'support/test_keys.dart';

final now = DateTime.utc(2026, 12, 8, 12);
final seconds = now.millisecondsSinceEpoch ~/ 1000;
const rules = JwtRules(issuer: 'https://id.example', audience: 'shop-api');

Map<String, Object?> claims([Map<String, Object?> changes = const {}]) => {
  'iss': 'https://id.example',
  'aud': 'shop-api',
  'sub': 'stf_1',
  'exp': seconds + 300,
  ...changes,
};

RawRequest request([List<String> authorization = const []]) => RawRequest(
  method: HttpMethod.get,
  uri: Uri.parse('/me'),
  headers: Headers.of({'authorization': authorization}),
  body: RequestBody.empty(),
  meta: const RequestMeta(requestId: RequestId('req_1'), source: 'test'),
);

void main() {
  late TestKey key;
  setUpAll(() => key = TestKey.ed25519());

  BearerJwtAuthenticator<String> authenticator({
    ResolveUser<String>? resolveUser,
    String? tenantClaim,
    String scopesClaim = 'scope',
    String? realm,
    Checked<JwksResponse>? jwks,
  }) => BearerJwtAuthenticator<String>(
    rules: rules,
    jwks: JwksCache(
      Uri.parse('https://id.example/jwks'),
      fetch: (_) async =>
          jwks ??
          Pass(
            JwksResponse({
              'keys': [key.jwk],
            }),
          ),
      clock: MkClock(now),
    ),
    resolveUser: resolveUser,
    tenantClaim: tenantClaim,
    scopesClaim: scopesClaim,
    realm: realm,
    clock: MkClock(now),
  );

  test('a correct token gives the identity of its claims', () async {
    final token = key.token(
      claims({'scope': 'orders:read  orders:write', 'org_id': 't_42', 'auth_time': seconds - 30}),
    );
    final outcome = await authenticator(tenantClaim: 'org_id').authenticate(request(['Bearer $token']), 'deps');
    final identity = (outcome as Authenticated).identity;
    expect((identity.subject, identity.issuer, identity.kind), ('stf_1', 'https://id.example', CredentialKind.user));
    expect(identity.scopes, {'orders:read', 'orders:write'});
    expect((identity.tenant, identity.authenticatedAt), ('t_42', now.subtract(const Duration(seconds: 30))));
    expect(identity.claims['org_id'], 't_42');
  });

  test('an auth_time out of the range of a date gives no time, and does not throw', () async {
    final token = key.token(claims({'auth_time': 99999999999999}));
    final outcome = await authenticator().authenticate(request(['Bearer $token']), 'deps');
    expect((outcome as Authenticated).identity.authenticatedAt, isNull);
  });

  test('the scopes can be a list in an other claim, and the scheme ignores the case', () async {
    final token = key.token(
      claims({
        'permissions': ['a', 'b', 3],
      }),
    );
    final outcome = await authenticator(scopesClaim: 'permissions').authenticate(request(['bearer  $token']), '');
    expect((outcome as Authenticated).identity.scopes, {'a', 'b'});
  });

  test('a request without a Bearer credential is anonymous, with a challenge', () async {
    for (final headers in [
      <String>[],
      ['Basic dXNlcjpwYXNz'],
      ['Bearerish x'],
    ]) {
      final outcome = await authenticator(realm: 'shop').authenticate(request(headers), '');
      expect((outcome as Anonymous).challenges, ['Bearer realm="shop"'], reason: '$headers');
    }
  });

  test('a token that is not correct is refused with invalid_token', () async {
    final cases = {
      'Bearer': 'malformed',
      'Bearer a b': 'malformed',
      'Bearer ${key.token(claims({'aud': 'other'}))}': 'audience',
      'Bearer ${key.token(claims({'sub': null}))}': 'malformed',
      'Bearer ${key.token(claims({'exp': seconds - 3600}))}': 'expired',
    };
    for (final MapEntry(key: header, value: reason) in cases.entries) {
      final outcome = await authenticator().authenticate(request([header]), '') as Refused;
      expect((outcome.issues.single.kind as AuthenticationInvalid).reason, reason, reason: header);
      expect(outcome.challenges, ['Bearer error="invalid_token"']);
    }
  });

  test('two Authorization headers are refused', () async {
    final token = key.token(claims());
    final outcome = await authenticator().authenticate(request(['Bearer $token', 'Bearer $token']), '');
    expect(((outcome as Refused).issues.single.kind as AuthenticationInvalid).reason, 'malformed');
  });

  test('if the keys cannot be fetched, the refusal has the upstream issue', () async {
    final failed = Fail<JwksResponse>(Issues.single(const UpstreamTimedOut('jwks')));
    final outcome = await authenticator(jwks: failed).authenticate(request(['Bearer ${key.token(claims())}']), '');
    expect((outcome as Refused).issues.single.code, 'cadence.upstream_timeout');
  });

  test('resolveUser gets the subject and the dependencies, and gives the user', () async {
    final calls = <(String, String)>[];
    Future<Checked<Object?>> resolve(String subject, String deps) async {
      calls.add((deps, subject));
      return Pass(subject == 'stf_1' ? 'Ada' : null);
    }

    final found = await authenticator(
      resolveUser: resolve,
    ).authenticate(request(['Bearer ${key.token(claims())}']), 'd');
    expect((found as Authenticated).identity.user, 'Ada');
    expect(calls, [('d', 'stf_1')]);

    final other = key.token(claims({'sub': 'stf_9'}));
    final missing = await authenticator(resolveUser: resolve).authenticate(request(['Bearer $other']), 'd');
    expect((missing as Refused).issues.single.code, 'cadence.identity_unresolvable');
  });

  test('in an app, a bad token is a 401 with the challenge and the reason in the trace only', () async {
    final endpoint = Endpoint<String>(
      name: 'GetMe',
      method: HttpMethod.get,
      path: '/me',
      incoming: RequestContract<String>(name: 'IncomingMe', read: (r) => r.build(() => '')),
      authentication: .required,
      responses: const {},
    );
    final app = App.build<String, String>(
      routes: [Route.of(endpoint, (_) => const _NoContent())],
      root: 'root',
      work: const UnitOfWork.none(reason: 'no store'),
      authenticator: authenticator(),
      observability: Observability(logs: LogPolicy.json(write: (_) {})),
    ).valueOrNull!;
    final expired = key.token(claims({'exp': seconds - 3600}));
    final handled = await app.handle(request(['Bearer $expired']));
    expect(handled.response.status, 401);
    expect(handled.response.headers.values('www-authenticate'), ['Bearer error="invalid_token"']);
    expect(handled.trace, hasNote('auth.reason', 'expired'));
    final anonymous = await app.handle(request());
    expect(anonymous.response.headers.values('www-authenticate'), ['Bearer']);
  });
}

final class _NoContent extends ActionHandler<String> {
  const _NoContent();

  @override
  Future<Reply> handle(String incoming, RequestContext ctx) async => const Reply.noContent();
}
