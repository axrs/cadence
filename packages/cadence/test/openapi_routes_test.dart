import 'dart:convert';

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:crypto/crypto.dart';
import 'package:test/test.dart';

Checked<String> _readNothing(RequestReader r) => r.build(() => '');

final class _Empty extends ActionHandler<String> {
  const _Empty();

  @override
  Future<Reply> handle(String incoming, RequestContext ctx) async => const Reply.noContent();
}

const v1 = ApiVersion.major(1);
const v2 = ApiVersion.major(2);

Route<Object?, String> _route(String name, String path, Versions versions, {Authentication? authentication}) =>
    Route.of(
      Endpoint<String>.get(
        path,
        name: name,
        incoming: const RequestContract<String>(name: 'Incoming', read: _readNothing),
        authentication: authentication ?? .none,
        responses: const {204: ResponseSpec.empty()},
        versions: versions,
      ),
      (_) => const _Empty(),
    );

final _api = [
  _route('SearchV1', '/search', const Versions.range(from: v1, until: v2)),
  _route('Search', '/search', const Versions.from(v2)),
  _route('ListOrders', '/orders', .all, authentication: .required),
];

/// The versions of the app: a path source and a header source, as the default.
final _policy = VersionPolicy(
  scheme: .major,
  versions: [
    VersionInfo(v1, released: DateTime.utc(2026)),
    VersionInfo(v2, released: DateTime.utc(2026, 6)),
  ],
);

App<String, String> _app(List<Route<Object?, String>> routes) => App.build<String, String>(
  routes: routes,
  root: 'root',
  work: const UnitOfWork.none(reason: 'no store'),
  versions: _policy,
  authenticator: MkAuthenticator<String>.anonymous(),
  observability: Observability(logs: LogPolicy.json(write: (_) {})),
).valueOrNull!;

final _served = _app([..._api, ...openApiRoutes(_api, title: 'shop', versions: _policy)]);

Future<RawResponse> _get(App<String, String> app, String target, {Map<String, String> headers = const {}}) async =>
    (await app.handle(
      RawRequest(
        method: HttpMethod.get,
        uri: Uri.parse(target),
        headers: Headers.of(headers),
        body: RequestBody.empty(),
        meta: const RequestMeta(requestId: RequestId('req_1'), source: 'test'),
      ),
    )).response;

Map<String, Object?> _json(RawResponse response) =>
    jsonDecode(utf8.decode(response.body.bytes!)) as Map<String, Object?>;

/// The document that `cadence openapi` makes for the [version] of the app.
Map<String, Object?> _cli(App<String, String> app, ApiVersion version) => openApiDocument(
  contractSnapshotData(app.routes, version: version),
  title: 'shop',
  version: '$version',
  routes: {
    for (final route in app.describe().toData()['routes']! as List<Object?>)
      (route! as Map<String, Object?>)['endpoint']! as String: route as Map<String, Object?>,
  },
  versioning: openApiVersioning(app.versions, version),
);

/// The parts of the page of the built-in viewer.
final viewerPage = [
  contains('<title>Shop &lt;API&gt;</title>'),
  contains('<body data-document="openapi.json">'),
  contains('<script src="openapi/viewer.js"></script>'),
  contains('<link rel="stylesheet" href="openapi/viewer.css">'),
];

/// The parts of the page of Redoc.
final redocPage = [
  contains('<title>Shop &lt;API&gt;</title>'),
  contains('<redoc spec-url="openapi.json"></redoc>'),
  contains('<script src="$_redoc"></script>'),
];

void main() {
  group('GET /openapi.json', () {
    test('gives JSON', () async {
      final first = await _get(_served, '/openapi.json');
      expect((first.status, first.body.contentType), (200, 'application/json'));
    });

    for (final (target, version) in [('/openapi.json', v1), ('/v2/openapi.json', v2)]) {
      test('at $target gives the document of the version, the same as cadence openapi', () async {
        expect(_json(await _get(_served, target)), _cli(_served, version));
      });
    }

    test('of the version 1 has its paths, with their security', () async {
      final document = _json(await _get(_served, '/openapi.json'));
      expect((document['info']! as Map)['version'], '1');
      final paths = document['paths']! as Map<String, Object?>;
      expect(paths.keys, ['/orders', '/search']);
      expect(((paths['/orders']! as Map)['get']! as Map)['security'], [
        {'bearer': <Object?>[]},
      ]);
    });

    test('of the version 2 has the server of the version, and its operations', () async {
      final second = _json(await _get(_served, '/v2/openapi.json'));
      expect((second['info']! as Map)['version'], '2');
      expect(second['servers'], [
        {'url': '/v2'},
      ]);
      expect((((second['paths']! as Map)['/search']! as Map)['get']! as Map)['operationId'], 'Search');
    });
  });

  test('the document has no hidden route, and the routes of the document are hidden', () {
    final [route] = openApiRoutes(_api, title: 'shop', ui: .none);
    expect(
      (route.hidden, route.endpoint.path, route.endpoint.authentication),
      (
        true,
        '/openapi.json',
        Authentication.none,
      ),
    );
    expect(contractSnapshotData([route]), isEmpty);
    final hidden = Route<Object?, String>.of(_api.first.endpoint, _api.first.create, hidden: true);
    final document = openApiDocument(
      contractSnapshotData([hidden, _api.last]),
      title: 'shop',
      version: '1',
    );
    expect((document['paths']! as Map).keys, ['/orders']);
  });

  test('the response has an ETag from the hash, and If-None-Match with it gives 304', () async {
    final first = await _get(_served, '/openapi.json');
    final etag = first.headers.first('etag')!;
    expect(etag, matches(RegExp(r'^"[A-Za-z0-9_-]{24}"$')));
    expect((await _get(_served, '/openapi.json')).headers.first('etag'), etag, reason: 'the document is kept');
    expect((await _get(_served, '/v2/openapi.json')).headers.first('etag'), isNot(etag));
    final cached = await _get(_served, '/openapi.json', headers: {'if-none-match': etag});
    expect(cached.status, 304);
  });

  test('the document route documents its 304, so a strict MkApp accepts it', () async {
    final app = MkApp<String>(
      routes: [
        ..._api,
        ...openApiRoutes(_api, title: 'shop'),
      ],
      deps: 'deps',
      authenticator: MkAuthenticator.anonymous(),
      work: const UnitOfWork.none(reason: 'the test has no store'),
    );
    final etag = (await app.send(MkRequest.get('/openapi.json'))).headers.first('etag')!;
    expect(await app.send(MkRequest.get('/openapi.json').header('if-none-match', etag)), hasStatus(304));
  });

  test('the path, the access and the authenticator of the routes come from the app', () async {
    final [route] = openApiRoutes(
      _api,
      title: 'shop',
      path: '/docs/api',
      authentication: .required,
      access: const Access(scopes: {'docs:read'}),
      ui: .none,
    );
    expect(route.endpoint.path, '/docs/api.json');
    expect(route.endpoint.access.scopes, {'docs:read'});
    final app = _app([..._api, route]);
    expect((await _get(app, '/docs/api.json')).status, 401);
  });

  viewerTests();

  test('an app that does not add the routes serves no document', () async {
    expect((await _get(_app(_api), '/openapi.json')).status, 404);
  });
}

const _redoc = 'https://cdn.example/redoc/v2.5.0/redoc.standalone.js';

String _text(RawResponse response) => utf8.decode(response.body.bytes!);

void viewerTests() {
  test('the HTML policy keeps its fixed directives, and a route policy only adds sources', () {
    expect(SecureHeaders.htmlPolicyWith(null), SecureHeaders.htmlPolicy);
    expect(
      SecureHeaders.htmlPolicyWith(
        "script-src https://cdn.example; default-src 'none'; frame-ancestors *; img-src data:",
      ),
      "default-src 'self'; object-src 'none'; frame-ancestors 'none'; base-uri 'none'; "
      "script-src 'self' https://cdn.example; img-src 'self' data:",
    );
  });

  group('by default', () {
    final routes = openApiRoutes(_api, title: 'Shop <API>');
    final app = _app([..._api, ...routes]);

    test('the routes are the document, the viewer and its files, and each is hidden', () {
      expect(routes.map((route) => (route.endpoint.name, route.endpoint.path, route.hidden)), [
        ('GetOpenApiDocument', '/openapi.json', true),
        ('GetOpenApiViewer', '/openapi', true),
        ('GetOpenApiViewerScript', '/openapi/viewer.js', true),
        ('GetOpenApiViewerStyles', '/openapi/viewer.css', true),
      ]);
    });

    test('GET /openapi gives the built-in viewer, with the files of the app', () async {
      final page = await _get(app, '/openapi', headers: {'accept': 'text/html'});
      expect(page.status, 200);
      expect(_text(page), allOf(viewerPage));
    });

    test('the viewer has no inline script, so it adds no source to the policy', () async {
      final page = await _get(app, '/openapi', headers: {'accept': 'text/html'});
      expect(_text(page), isNot(contains('<script>')));
      expect(page.headers.first('content-security-policy'), SecureHeaders.htmlPolicy);
    });

    test('the app serves the script of the viewer, which does not write HTML', () async {
      final script = await _get(app, '/openapi/viewer.js', headers: {'accept': '*/*'});
      expect((script.status, script.body.contentType), (200, 'text/javascript; charset=utf-8'));
      expect(_text(script), allOf(contains('textContent'), isNot(contains('innerHTML'))));
    });

    test('the app serves the styles of the viewer, with a tag', () async {
      final styles = await _get(app, '/openapi/viewer.css', headers: {'accept': 'text/css,*/*;q=0.1'});
      expect((styles.status, styles.body.contentType), (200, 'text/css; charset=utf-8'));
      final cached = await _get(app, '/openapi/viewer.css', headers: {'if-none-match': styles.headers.first('etag')!});
      expect(cached.status, 304);
    });
  });

  test('OpenApiUi.none serves only the document', () {
    expect(openApiRoutes(_api, title: 'shop', ui: .none).map((route) => route.endpoint.path), ['/openapi.json']);
  });

  group('with OpenApiUi.redoc', () {
    final app = _app([..._api, ...openApiRoutes(_api, title: 'Shop <API>', ui: const OpenApiUi.redoc(_redoc))]);

    test('GET /openapi gives an HTML page that loads the script and reads openapi.json', () async {
      final page = await _get(app, '/openapi', headers: {'accept': 'text/html'});
      expect((page.status, page.body.contentType), (200, 'text/html; charset=utf-8'));
      expect(_text(page), allOf(redocPage));
    });

    test('the page allows the script of the CDN and workers', () async {
      final page = await _get(app, '/openapi', headers: {'accept': 'text/html'});
      final policy = page.headers.first('content-security-policy')!;
      expect(policy, startsWith("default-src 'self'; object-src 'none'; frame-ancestors 'none'; base-uri 'none'"));
      expect(policy, allOf(contains("script-src 'self' https://cdn.example;"), contains('worker-src')));
    });

    test('the page of a version reads the document of that version', () async {
      expect(_text(await _get(app, '/v2/openapi')), contains('spec-url="openapi.json"'));
      expect((await _get(app, '/v2/openapi.json')).status, 200);
    });

    test('a JSON response keeps the API policy', () async {
      expect(
        (await _get(app, '/openapi.json')).headers.first('content-security-policy'),
        SecureHeaders.values['Content-Security-Policy'],
      );
    });
  });

  test('with OpenApiUi.swagger, the inline script has its hash in the policy', () async {
    final routes = openApiRoutes(
      _api,
      title: 'shop',
      path: '/docs',
      ui: const OpenApiUi.swagger('https://cdn.example/swagger.js', 'https://styles.example/swagger.css'),
    );
    expect(routes.map((route) => (route.endpoint.name, route.endpoint.path, route.hidden)), [
      ('GetOpenApiDocument', '/docs.json', true),
      ('GetOpenApiViewer', '/docs', true),
    ]);
    final page = await _get(_app([..._api, ...routes]), '/docs');
    final html = _text(page);
    final init = RegExp('<script>(.*)</script>').firstMatch(html)![1]!;
    expect(init, '''SwaggerUIBundle({url: "docs.json", dom_id: '#swagger-ui'});''');
    final hash = base64.encode(sha256.convert(utf8.encode(init)).bytes);
    expect(page.headers.first('content-security-policy'), contains("'sha256-$hash'"));
    expect(page.headers.first('content-security-policy'), contains("style-src 'self' https://styles.example"));
    expect(html, contains('<link rel="stylesheet" href="https://styles.example/swagger.css">'));
  });
}
