import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:test/test.dart';

/// Authenticates the subject of the header `x-subject`. A request with no header is anonymous.
final class SubjectAuthenticator implements Authenticator<String> {
  const SubjectAuthenticator();

  @override
  Future<AuthOutcome> authenticate(RawRequest request, String dependencies) async =>
      switch (request.header('x-subject')) {
        final subject? => Authenticated(Identity(subject: subject, issuer: 'test', kind: CredentialKind.user)),
        null => const Anonymous(),
      };
}

Checked<String> readId(RequestReader r) {
  final id = r.path('id', const TextRule());
  return r.build(() => id());
}

/// Gives `204` with its own `Cache-Control`. The id `nope` gives a 404.
final class NoteHandler extends ActionHandler<String> {
  const NoteHandler();

  @override
  Future<Reply> handle(String incoming, RequestContext ctx) async {
    if (incoming == 'nope') return Reply.fail(NotFound('note', incoming));
    return Reply.noContent(headers: Headers.of({'cache-control': 'max-age=1'}));
  }
}

const public = CachePolicy.public(maxAge: Duration(minutes: 5), staleWhileRevalidate: Duration(minutes: 1));
const private = CachePolicy.private(maxAge: Duration(seconds: 30));

Route<Object?, String> route(String name, CachePolicy cache, {Authentication auth = Authentication.optional}) =>
    Route.of(
      Endpoint<String>(
        name: name,
        method: HttpMethod.get,
        path: '/$name/:id',
        incoming: const RequestContract<String>(name: 'IncomingNote', read: readId),
        authentication: auth,
        responses: const {
          204: ResponseSpec.empty(headers: {'cache-control'}),
        },
        issues: const {NotFound.info},
        cache: cache,
      ),
      (_) => const NoteHandler(),
    );

Checked<App<String, String>> build(List<Route<Object?, String>> routes) => App.build<String, String>(
  routes: routes,
  root: 'root',
  work: const UnitOfWork.none(reason: 'test'),
  authenticator: const SubjectAuthenticator(),
  observability: Observability(logs: LogPolicy.json(write: (_) {}, summary: false)),
);

final app = build([route('public', public), route('private', private), route('none', CachePolicy.none)]).valueOrNull!;

Future<String?> cacheControl(String uri, {String? subject}) async => (await app.handle(
  RawRequest(
    method: HttpMethod.get,
    uri: Uri.parse(uri),
    headers: Headers.of({'x-subject': ?subject}),
    body: RequestBody.empty(),
    meta: const RequestMeta(requestId: 'req_1', source: 'test'),
  ),
)).response.headers.first('cache-control');

void main() {
  test('the header value of each policy', () {
    expect(public.headerValue, 'public, max-age=300, stale-while-revalidate=60');
    expect(private.headerValue, 'private, max-age=30');
    expect(CachePolicy.none.headerValue, isNull);
    expect(
      const Endpoint<String>.get(
        '/x',
        name: 'X',
        incoming: RequestContract<String>(name: 'X', read: readId),
        authentication: Authentication.none,
        responses: {},
      ).cache,
      CachePolicy.none,
    );
  });

  test('a success of an endpoint with a policy gets the policy, in place of the value of the handler', () async {
    expect(await cacheControl('/public/n1'), 'public, max-age=300, stale-while-revalidate=60');
    expect(await cacheControl('/private/n1'), 'private, max-age=30');
  });

  test('a problem does not get the policy', () async {
    expect(await cacheControl('/public/nope'), isNull);
    expect(await cacheControl('/public/nope', subject: 'ada'), 'no-store');
  });

  test('for an authenticated caller, a private policy applies, and a public policy gives no-store', () async {
    expect(await cacheControl('/private/n1', subject: 'ada'), 'private, max-age=30');
    expect(await cacheControl('/public/n1', subject: 'ada'), 'no-store');
  });

  test('an endpoint with no policy keeps the value of the handler, or gives no-store to a caller', () async {
    expect(await cacheControl('/none/n1'), 'max-age=1');
    expect(await cacheControl('/none/n1', subject: 'ada'), 'no-store');
  });

  test('App.build fails for a public policy on an endpoint that requires authentication', () {
    final issues = build([route('mine', public, auth: Authentication.required)]).issuesOrNull!;
    expect(
      issues.single.kind,
      const Inconsistent(['cache', 'authentication'], 'public_cache_with_authentication'),
    );
    expect(build([route('mine', private, auth: Authentication.required)]), isA<Pass<Object?>>());
  });
}
