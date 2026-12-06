import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:test/test.dart';

Checked<String> readNothing(RequestReader r) => r.build(() => '');

/// Answers `204` with an `ETag`.
final class NoteHandler extends ActionHandler<String> {
  const NoteHandler();

  @override
  Future<Reply> handle(String incoming, RequestContext ctx) async =>
      Reply.noContent(headers: Headers.of({'etag': '"n1"'}));
}

const shop = Cors.allow(origins: {'https://shop.example', 'https://*.shop.example'}, credentials: true);

Checked<App<String, String>> build(
  Cors? cors, {
  VersionPolicy versions = const VersionPolicy.single(),
  bool ownOptions = false,
}) => App.build<String, String>(
  routes: [
    for (final method in [HttpMethod.get, HttpMethod.put, if (ownOptions) HttpMethod.options])
      Route.of(
        Endpoint<String>(
          name: 'Note${method.value}',
          method: method,
          path: '/note',
          incoming: const RequestContract<String>(name: 'IncomingNote', read: readNothing),
          authentication: .none,
          preconditions: .none,
          responses: const {
            204: ResponseSpec.empty(headers: {'etag'}),
          },
        ),
        (_) => const NoteHandler(),
      ),
  ],
  root: 'root',
  work: const UnitOfWork.none(reason: 'no store'),
  versions: versions,
  security: SecurityPolicy.strict(cors: cors),
  observability: Observability(logs: LogPolicy.json(write: (_) {})),
);

Future<Handled> send(
  HttpMethod method, {
  Cors? cors = shop,
  String? origin = 'https://shop.example',
  String? requestMethod,
  String path = '/note',
  VersionPolicy versions = const VersionPolicy.single(),
  bool ownOptions = false,
}) => build(cors, versions: versions, ownOptions: ownOptions).valueOrNull!.handle(
  RawRequest(
    method: method,
    uri: Uri.parse(path),
    headers: Headers.of({'origin': ?origin, 'access-control-request-method': ?requestMethod}),
    body: RequestBody.empty(),
    meta: const RequestMeta(requestId: RequestId('req_1'), source: 'test'),
  ),
);

final majors = VersionPolicy(
  scheme: .major,
  versions: [VersionInfo(const ApiVersion.major(1), released: DateTime.utc(2026))],
);

void main() {
  group('Cors.allows', () {
    test('agrees with a named origin and with a subdomain of a wildcard', () {
      expect(shop.allows('https://shop.example'), isTrue);
      expect(shop.allows('https://admin.shop.example'), isTrue);
      expect(shop.allows('https://a.b.shop.example'), isTrue);
      expect(shop.allows('https://shop.example:443'), isTrue);
    });

    for (final (name, origin) in [
      ('a different scheme', 'http://shop.example'),
      ('a different port', 'https://shop.example:8443'),
      ('a different host', 'https://evilshop.example'),
      ('a suffix', 'https://shop.example.evil.test'),
      ('null', 'null'),
      ('a path', 'https://shop.example/path'),
      ('a value that is not an origin', 'not an origin'),
    ]) {
      test('refuses $name: $origin', () {
        expect(shop.allows(origin), isFalse);
      });
    }

    test('* agrees with each origin, but not with null', () {
      const any = Cors.allow(origins: {'*'});
      expect((any.allows('https://a.test'), any.allows('null')), (true, false));
      expect((any.allows('capacitor://localhost'), any.allows('chrome-extension://abcdef')), (true, true));
    });

    test('an entry can have a scheme that is not http, for an app in Capacitor or Tauri', () {
      const app = Cors.allow(origins: {'capacitor://localhost', 'tauri://localhost'});
      expect(app.isValidOrigin('capacitor://localhost'), isTrue);
      expect((app.allows('capacitor://localhost'), app.allows('tauri://localhost')), (true, true));
      expect((app.allows('https://localhost'), app.allows('capacitor://evil.example')), (false, false));
    });
  });

  group('App.build', () {
    test('fails for * with credentials and for an origin that is not valid', () {
      final issues = build(
        const Cors.allow(origins: {'*', 'https://shop.example/app'}, credentials: true),
      ).issuesOrNull!;
      expect(issues.map((issue) => issue.kind), [
        const Inconsistent(['origins', 'credentials'], 'any_origin_with_credentials'),
        const InvalidFormat(.uri),
      ]);
    });
  });

  group('a short host with no wildcard', () {
    const short = Cors.allow(origins: {'https://x.com'});

    test('refuses another origin, and does not throw', () {
      expect(short.allows('https://x.com'), isTrue);
      expect(short.allows('https://evil.example'), isFalse);
    });

    test('a preflight from another origin gets 204 with no allowed origin', () async {
      final handled = await send(HttpMethod.options, cors: short, origin: 'https://evil.example', requestMethod: 'PUT');
      expect(handled.response.status, 204);
      expect(handled.response.headers.first('access-control-allow-origin'), isNull);
    });

    test('a GET from another origin keeps the security headers', () async {
      final handled = await send(HttpMethod.get, cors: short, origin: 'https://evil.example');
      expect(handled.response.status, 204);
      expect(handled.response.headers.first('x-content-type-options'), 'nosniff');
    });
  });

  group('a preflight', () {
    test('from an allowed origin gets the origin and the methods of the route', () async {
      final handled = await send(HttpMethod.options, requestMethod: 'PUT');
      final headers = handled.response.headers;
      expect(handled.response.status, 204);
      expect(headers.first('access-control-allow-origin'), 'https://shop.example');
      expect(headers.first('access-control-allow-methods'), 'GET, PUT, HEAD, OPTIONS');
    });

    test('from an allowed origin gets the headers, the credentials and the max age', () async {
      final headers = (await send(HttpMethod.options, requestMethod: 'PUT')).response.headers;
      expect(headers.first('access-control-allow-headers'), contains('idempotency-key'));
      expect(headers.first('access-control-allow-credentials'), 'true');
      expect(headers.first('access-control-max-age'), '3600');
    });

    test('from an allowed origin varies on the origin and the method, and exposes no headers', () async {
      final headers = (await send(HttpMethod.options, requestMethod: 'PUT')).response.headers;
      expect(headers.values('vary'), containsAll(['Origin', 'Access-Control-Request-Method']));
      expect(headers.first('access-control-expose-headers'), isNull);
    });

    test('from an allowed origin records the note cors.preflight', () async {
      final handled = await send(HttpMethod.options, requestMethod: 'PUT');
      expect(
        handled.trace.steps.whereType<NoteRecorded>().singleWhere((note) => note.key == 'cors.preflight').value,
        'allowed',
      );
    });

    test('to a route with its own OPTIONS endpoint gets the answer of the route and the CORS headers', () async {
      final handled = await send(HttpMethod.options, requestMethod: 'PUT', ownOptions: true);
      final headers = handled.response.headers;
      expect((handled.response.status, headers.first('etag')), (204, '"n1"'));
      expect(headers.first('access-control-allow-origin'), 'https://shop.example');
      expect(headers.first('access-control-allow-methods'), contains('PUT'));
    });

    test('from an origin that is not allowed, to a route with its own OPTIONS endpoint, gets no CORS', () async {
      final refused = await send(
        HttpMethod.options,
        origin: 'https://evil.test',
        requestMethod: 'PUT',
        ownOptions: true,
      );
      expect(refused.response.headers.first('access-control-allow-origin'), isNull);
    });

    test('allows the version header of the policy', () async {
      final handled = await send(HttpMethod.options, requestMethod: 'GET', versions: majors);
      expect(handled.response.headers.first('access-control-allow-headers'), contains('api-version'));
    });

    for (final (name, versions) in [
      (
        'requires a version in a header',
        VersionPolicy(
          scheme: .major,
          versions: [VersionInfo(const ApiVersion.major(1), released: DateTime.utc(2026))],
          sources: const [VersionSource.header('api-version')],
          whenMissing: const MissingVersion.required(),
        ),
      ),
      ('has versions in the path', majors),
    ]) {
      test('needs no version, also when the app $name', () async {
        final handled = await send(HttpMethod.options, requestMethod: 'PUT', versions: versions);

        expect(handled.response.status, 204);
        expect(handled.response.headers.first('access-control-allow-origin'), 'https://shop.example');
        expect(handled.response.headers.first('allow'), 'GET, PUT, HEAD, OPTIONS');
      });
    }

    test('needs no version in a path that has a version', () async {
      final pathed = await send(HttpMethod.options, requestMethod: 'PUT', versions: majors, path: '/v1/note');
      expect(pathed.response.headers.first('access-control-allow-origin'), 'https://shop.example');
    });

    test('from an origin that is not allowed gets only Allow', () async {
      final handled = await send(HttpMethod.options, origin: 'https://evil.test', requestMethod: 'PUT');
      expect(handled.response.status, 204);
      expect(handled.response.headers.first('allow'), 'GET, PUT, HEAD, OPTIONS');
      expect(handled.response.headers.first('access-control-allow-origin'), isNull);
    });

    test('with no CORS is a plain OPTIONS', () async {
      final handled = await send(HttpMethod.options, cors: null, requestMethod: 'PUT');
      expect(handled.response.headers.first('access-control-allow-origin'), isNull);
    });
  });

  group('a request that is not a preflight', () {
    test('from an allowed origin gets the origin and the credentials, and varies on the origin', () async {
      final handled = await send(HttpMethod.get, versions: majors);
      final headers = handled.response.headers;
      expect((handled.response.status, headers.first('access-control-allow-origin')), (204, 'https://shop.example'));
      expect(headers.first('access-control-allow-credentials'), 'true');
      expect(headers.values('vary'), contains('Origin'));
    });

    test('from an allowed origin gets the exposed headers, with the version header', () async {
      final headers = (await send(HttpMethod.get, versions: majors)).response.headers;
      expect(headers.first('access-control-expose-headers'), allOf(contains('etag'), contains('api-version')));
    });

    test('a problem also gets the CORS headers', () async {
      final handled = await send(HttpMethod.get, path: '/nothing');
      expect(handled.response.status, 404);
      expect(handled.response.headers.first('access-control-allow-origin'), 'https://shop.example');
    });

    for (final (name, origin) in [('an origin that is not allowed', 'https://evil.test'), ('no origin', null)]) {
      test('with $name gets only Vary: Origin', () async {
        final headers = (await send(HttpMethod.get, origin: origin)).response.headers;
        expect(headers.first('access-control-allow-origin'), isNull);
        expect(headers.values('vary'), contains('Origin'));
      });
    }

    test('* with no credentials sends * and no Vary: Origin', () async {
      final headers = (await send(HttpMethod.get, cors: const Cors.allow(origins: {'*'}))).response.headers;
      expect(headers.first('access-control-allow-origin'), '*');
      expect(headers.first('access-control-allow-credentials'), isNull);
      expect(headers.values('vary'), isNot(contains('Origin')));
    });

    test('with no CORS gets no CORS header', () async {
      final headers = (await send(HttpMethod.get, cors: null)).response.headers;
      expect(headers.first('access-control-allow-origin'), isNull);
      expect(headers.values('vary'), isNot(contains('Origin')));
    });
  });
}
