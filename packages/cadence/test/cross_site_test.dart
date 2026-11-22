import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:test/test.dart';

Checked<int> _readNothing(RequestReader r) => r.build(() => 0);

const _incoming = RequestContract(name: 'IncomingNothing', read: _readNothing);

Endpoint<int> _write(String path, String name, {Authentication authentication = .required}) => Endpoint.post(
  path,
  name: name,
  incoming: _incoming,
  authentication: authentication,
  idempotency: const Idempotency.notApplicable(reason: 'a test'),
  responses: const {204: ResponseSpec.empty()},
);

const _read = Endpoint.get(
  '/notes',
  name: 'ListNotes',
  incoming: _incoming,
  authentication: .required,
  responses: {204: ResponseSpec.empty()},
);

final class _Ok extends ActionHandler<int> {
  const _Ok();

  @override
  Future<Reply> handle(int incoming, RequestContext ctx) async => const Reply.noContent();
}

/// Authenticates a caller with the cookie `sid`.
final class _CookieAuthenticator implements Authenticator<Object?>, ReadsCookies {
  const _CookieAuthenticator();

  @override
  bool get readsCookies => true;

  @override
  Future<AuthOutcome> authenticate(RawRequest request, Object? dependencies) async => switch (request.cookies['sid']) {
    final sid? => Authenticated(Identity(subject: sid, issuer: 'test', kind: .user)),
    null => const Anonymous(),
  };
}

final _routes = <Route<Object?, Object?>>[
  Route.of(_write('/notes', 'AddNote'), (_) => const _Ok()),
  Route.of(_write('/callback', 'Callback', authentication: .optional), (_) => const _Ok()),
  Route.of(_write('/webhook', 'Webhook', authentication: .none), (_) => const _Ok()),
  Route.of(_read, (_) => const _Ok()),
];

MkApp<Object?> _app({SecurityPolicy security = const SecurityPolicy.strict(), Authenticator<Object?>? authenticator}) =>
    MkApp<Object?>(
      routes: _routes,
      dependencies: null,
      authenticator: authenticator ?? const _CookieAuthenticator(),
      work: const UnitOfWork.none(reason: 'a test'),
      security: security,
    );

MkRequest _post(String path) => MkRequest.post(path).cookie('sid', 'usr_1');

void main() {
  group('a write to an endpoint that authenticates with a cookie', () {
    final app = _app();

    test('from another site gets 403 with CrossSiteRequest, before the authenticator', () async {
      final res = await app.send(_post('/notes').header('sec-fetch-site', 'cross-site'));
      expect(res, allOf(hasProblem(status: 403), hasIssue(code: 'cadence.cross_site_request')));
      expect(res.trace, visited([Node.isCrossSiteWrite]));
      expect(res.trace.steps.whereType<NodeVisited>().map((s) => s.node), isNot(contains(Node.isAuthorized)));
    });

    test('from the same origin, or with Sec-Fetch-Site: none, passes', () async {
      expect(await app.send(_post('/notes').header('sec-fetch-site', 'same-origin')), hasStatus(204));
      expect(await app.send(_post('/notes').header('sec-fetch-site', 'none')), hasStatus(204));
    });

    test('from another origin of the same site gets 403, unless sameSite is true', () async {
      final request = _post('/notes').header('sec-fetch-site', 'same-site');
      expect(await app.send(request), hasStatus(403));
      final relaxed = _app(security: const SecurityPolicy.strict(crossSite: CrossSiteWrites(sameSite: true)));
      expect(await relaxed.send(request), hasStatus(204));
    });

    test('with only an Origin header passes for the app and its origins, and gets 403 for another', () async {
      final own = await app.send(
        _post('/notes').header('host', 'notes.example').header('origin', 'https://notes.example'),
      );
      expect(own, hasStatus(204));
      expect(await app.send(_post('/notes').header('origin', 'https://evil.example')), hasStatus(403));
      expect(await app.send(_post('/notes').header('origin', 'null')), hasStatus(403));
      final trusted = _app(
        security: const SecurityPolicy.strict(crossSite: CrossSiteWrites(origins: {'https://*.shop.example'})),
      );
      final admin = _post(
        '/notes',
      ).header('sec-fetch-site', 'cross-site').header('origin', 'https://admin.shop.example');
      expect(await trusted.send(admin), hasStatus(204));
    });

    test('from a CORS origin passes only if CORS allows credentials', () async {
      final request = _post('/notes').header('sec-fetch-site', 'cross-site').header('origin', 'https://shop.example');
      final noCredentials = _app(
        security: const SecurityPolicy.strict(cors: Cors.allow(origins: {'https://shop.example'})),
      );
      expect(await noCredentials.send(request), hasStatus(403));
      final credentials = _app(
        security: const SecurityPolicy.strict(
          cors: Cors.allow(origins: {'https://shop.example'}, credentials: true),
        ),
      );
      expect(await credentials.send(request), hasStatus(204));
    });

    test('with no Sec-Fetch-Site and no Origin passes: the client is not a page', () async {
      expect(await app.send(_post('/notes')), hasStatus(204));
    });
  });

  group('the check does not apply', () {
    final app = _app(
      security: const SecurityPolicy.strict(crossSite: CrossSiteWrites(exempt: {'Callback'})),
    );
    MkRequest crossSite(MkRequest request) => request.header('sec-fetch-site', 'cross-site');

    test('to a safe method, an exempt endpoint, or an endpoint with no authentication', () async {
      final read = await app.send(crossSite(MkRequest.get('/notes').cookie('sid', 'usr_1')));
      expect(read, hasStatus(204));
      expect(read.trace.steps.whereType<NodeVisited>().map((s) => s.node), isNot(contains(Node.isCrossSiteWrite)));
      expect(await app.send(crossSite(_post('/callback'))), hasStatus(204));
      expect(await app.send(crossSite(_post('/webhook'))), hasStatus(204));
    });

    test('to an authenticator that does not read cookies', () async {
      final bearer = _app(authenticator: MkAuthenticator.anonymous());
      final res = await bearer.send(crossSite(MkRequest.post('/callback')));
      expect(res, hasStatus(204));
    });
  });

  test('App.build refuses an exempt endpoint that is not a route, and an origin that is not correct', () {
    final built = App.build<Object?, Object?>(
      routes: _routes,
      root: null,
      work: const UnitOfWork.none(reason: 'a test'),
      security: const SecurityPolicy.strict(
        crossSite: CrossSiteWrites(origins: {'shop.example'}, exempt: {'Missing'}),
      ),
    );
    expect(
      built.issuesOrNull?.map((issue) => issue.code),
      containsAll(['cadence.invalid_format', 'cadence.not_found']),
    );
  });

  test('expectSecureDefaults checks each write with a cookie', () => expectSecureDefaults(_app()));
}
