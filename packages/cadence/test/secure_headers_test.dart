import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:test/test.dart';

/// Authenticates the subject of the header `x-subject`. A request with no header is anonymous.
final class SubjectAuthenticator implements Authenticator<String> {
  const SubjectAuthenticator();

  @override
  Future<AuthOutcome> authenticate(RawRequest request, String deps) async => switch (request.header(
    'x-subject',
  )) {
    final subject? => Authenticated(Identity(subject: subject, issuer: 'test', kind: .user)),
    null => const Anonymous(),
  };
}

Checked<String> readId(RequestReader r) {
  final id = r.path('id', const TextRule());
  return r.build(() => id.value);
}

/// Gives a 204 with the headers that a careless handler sets. The id `nope` gives a 404.
final class LeakyHandler extends ActionHandler<String> {
  const LeakyHandler();

  @override
  Future<Reply> handle(String incoming, RequestContext ctx) async {
    if (incoming == 'nope') return Reply.fail(NotFound('note', id: incoming));
    return Reply.noContent(
      headers: const Headers.empty()
          .add('Server', 'nginx/1.2')
          .add('X-Powered-By', 'Dart')
          .add('Referrer-Policy', 'unsafe-url')
          .add('Cache-Control', 'public, max-age=600'),
    );
  }
}

Route<Object?, String> route(Authentication authentication) => Route.of(
  Endpoint<String>(
    name: 'Note${authentication.name}',
    method: HttpMethod.get,
    path: '/${authentication.name}/:id',
    incoming: const RequestContract<String>(name: 'IncomingNote', read: readId),
    authentication: authentication,
    responses: const {},
  ),
  (_) => const LeakyHandler(),
);

App<String, String> appWith({SecurityPolicy security = const SecurityPolicy.strict()}) => App.build<String, String>(
  routes: [route(.none), route(.optional), route(.required)],
  root: 'root',
  work: const UnitOfWork.none(reason: 'test'),
  authenticator: const SubjectAuthenticator(),
  security: security,
  observability: Observability(logs: LogPolicy.json(write: (_) {}, summary: false)),
).valueOrNull!;

Future<RawResponse> get(App<String, String> app, String uri, {String? subject}) async => (await app.handle(
  RawRequest(
    method: HttpMethod.get,
    uri: Uri.parse(uri),
    headers: subject == null ? const Headers.empty() : Headers.of({'x-subject': subject}),
    body: RequestBody.empty(),
    meta: const RequestMeta(requestId: RequestId('req_1'), source: 'test'),
  ),
)).response;

/// The headers of [response] without the body headers, by lower-case name.
Map<String, List<String>> headersOf(RawResponse response) => {
  for (final MapEntry(:key, :value) in response.headers.toMap().entries) key.toLowerCase(): value,
};

const golden = {
  'x-request-id': ['req_1'],
  'x-content-type-options': ['nosniff'],
  'content-security-policy': ["default-src 'none'; frame-ancestors 'none'; base-uri 'none'"],
  'referrer-policy': ['no-referrer'],
  'cross-origin-resource-policy': ['same-origin'],
  'cross-origin-opener-policy': ['same-origin'],
};

void main() {
  final app = appWith();

  test('an anonymous response has the security headers, and the engine replaces the headers of the handler', () async {
    expect(headersOf(await get(app, '/none/n1')), {
      ...golden,
      'cache-control': ['public, max-age=600'],
    });
  });

  test('an authenticated response also has Cache-Control: no-store', () async {
    expect(headersOf(await get(app, '/required/n1', subject: 'ada')), {
      ...golden,
      'cache-control': ['no-store'],
    });
    expect(headersOf(await get(app, '/optional/n1', subject: 'ada'))['cache-control'], ['no-store']);
    expect(headersOf(await get(app, '/optional/n1'))['cache-control'], ['public, max-age=600']);
  });

  for (final (name, path) in [
    ('a response with no route', '/none/nope'),
    ('a 404 with no route', '/missing'),
    ('a problem of the authentication', '/required/n1'),
  ]) {
    test('$name also has the security headers', () async {
      final headers = headersOf(await get(app, path));
      expect(headers, containsPair('x-content-type-options', ['nosniff']));
      expect(headers, containsPair('referrer-policy', ['no-referrer']));
    });
  }

  test('a problem of a request with a subject has no-store', () async {
    expect(headersOf(await get(app, '/required/nope', subject: 'ada'))['cache-control'], ['no-store']);
  });

  group('Strict-Transport-Security', () {
    test('is in the response to an HTTPS request to a host that is not local', () async {
      expect(headersOf(await get(app, 'https://api.shop.example/none/n1'))['strict-transport-security'], [
        'max-age=31536000; includeSubDomains',
      ]);
    });

    for (final (name, target) in [
      ('an HTTP request', 'http://api.shop.example/none/n1'),
      ('a request to localhost', 'https://localhost/none/n1'),
      ('a request to 127.0.0.1', 'https://127.0.0.1/none/n1'),
      ('a request with no host', '/none/n1'),
    ]) {
      test('is not in the response to $name', () async {
        expect(headersOf(await get(app, target)), isNot(contains('strict-transport-security')));
      });
    }

    test('the max age comes from SecureHeaders', () async {
      final short = appWith(
        security: const SecurityPolicy.strict(headers: SecureHeaders.api(hstsMaxAge: Duration(days: 1))),
      );
      expect(headersOf(await get(short, 'https://api.shop.example/none/n1'))['strict-transport-security'], [
        'max-age=86400; includeSubDomains',
      ]);
    });

    test('the relaxed preset does not send it', () async {
      final local = appWith(security: const SecurityPolicy.relaxed(environment: .local));
      final headers = headersOf(await get(local, 'https://api.shop.example/none/n1'));
      expect(headers, isNot(contains('strict-transport-security')));
      expect(headers['x-content-type-options'], ['nosniff']);
    });
  });
}
