import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:test/test.dart';

import 'support/fake_handler.dart';

Checked<String> readNothing(RequestReader r) => r.build(() => '');

const incoming = RequestContract<String>(name: 'Incoming', read: readNothing);

Route<Object?, String> route(String name, HttpMethod method, String path, {Versions versions = .all}) => Route.of(
  Endpoint<String>(
    name: name,
    method: method,
    path: path,
    incoming: incoming,
    authentication: .none,
    responses: const {},
    versions: versions,
  ),
  (deps) => FakeHandler('$name handler with $deps'),
);

final routes = [
  route('GetProduct', HttpMethod.get, '/products/:productId'),
  route('UpdateProduct', HttpMethod.patch, '/products/:productId'),
  route('GetFeatured', HttpMethod.get, '/products/featured'),
  route('ListProducts', HttpMethod.get, '/products'),
  route('CreateProduct', HttpMethod.post, '/products'),
  route('GetLine', HttpMethod.get, '/orders/:orderId/lines/:lineId'),
  route('GetMine', HttpMethod.get, '/orders/mine/lines/:lineId'),
  route('HeadTag', HttpMethod.head, '/tags/:tag'),
  route('GetTag', HttpMethod.get, '/tags/:tag'),
  route('GetNewTag', HttpMethod.get, '/tags/new'),
];

final table = RouteTable.build(routes).valueOrNull!;

/// The result as text: the name of the endpoint with the parameters, `404`, or `405` with `Allow`.
String find(HttpMethod method, String path) => describe(table.find(method, path));

/// The [lookup] as text: the name of the endpoint with the parameters, `404`, or `405` with `Allow`.
String describe(RouteLookup<String> lookup) => switch (lookup) {
  RouteMatched(:final route, :final parameters) => '${route.endpoint.name} $parameters',
  RouteNotFound() => '404',
  RouteNotInVersion() => '404 in this version',
  RouteMethodNotAllowed(:final allowHeader) => '405 $allowHeader',
};

void main() {
  group('find', () {
    // Each row: the method, the path, and the result.
    final table = <(HttpMethod, String, String)>[
      (HttpMethod.get, '/products/prd_1', 'GetProduct {productId: prd_1}'),
      (HttpMethod.patch, '/products/prd_1', 'UpdateProduct {productId: prd_1}'),
      (HttpMethod.get, '/products', 'ListProducts {}'),
      (HttpMethod.post, '/products', 'CreateProduct {}'),
      (HttpMethod.get, '/nothing', '404'),
      (HttpMethod.get, '/products/', '404'),
      (HttpMethod.get, '/products/prd_1/', '404'),
      (HttpMethod.delete, '/products/prd_1', '405 GET, PATCH, HEAD'),
      (HttpMethod.put, '/products', '405 GET, POST, HEAD'),
      (HttpMethod.post, '/products/featured', '405 GET, PATCH, HEAD'),
    ];

    for (final (method, path, expected) in table) {
      test('${method.value} $path gives $expected', () => expect(find(method, path), expected));
    }
  });

  group('parameter clashes', () {
    test('a literal segment wins over a parameter, in any sequence of the routes', () {
      expect(find(HttpMethod.get, '/products/featured'), 'GetFeatured {}');
      expect(find(HttpMethod.get, '/orders/mine/lines/l1'), 'GetMine {lineId: l1}');
      expect(find(HttpMethod.get, '/orders/o1/lines/l1'), 'GetLine {orderId: o1, lineId: l1}');
      final reversed = RouteTable.build(routes.reversed.toList()).valueOrNull!;
      final match = reversed.find(HttpMethod.get, '/products/featured') as RouteMatched<String>;
      expect(match.route.endpoint.name, 'GetFeatured');
    });

    test('a parameter takes a value that is equal to a literal of another method', () {
      expect(find(HttpMethod.patch, '/products/featured'), 'UpdateProduct {productId: featured}');
    });
  });

  group('HEAD', () {
    test('HEAD uses the GET route if the path has no HEAD route', () {
      expect(find(HttpMethod.head, '/products/prd_1'), 'GetProduct {productId: prd_1}');
    });

    test('a HEAD route wins over the GET route', () {
      expect(find(HttpMethod.head, '/tags/a'), 'HeadTag {tag: a}');
    });

    test('a more specific GET route wins over a HEAD route with a parameter', () {
      expect(find(HttpMethod.head, '/tags/new'), 'GetNewTag {}');
      expect(find(HttpMethod.get, '/tags/new'), 'GetNewTag {}');
    });
  });

  group('unicode paths', () {
    test('the parameters are decoded', () {
      expect(find(HttpMethod.get, '/products/caf%C3%A9'), 'GetProduct {productId: café}');
      expect(find(HttpMethod.get, '/tags/東京'), 'GetTag {tag: 東京}');
    });
  });

  group('allowedMethods', () {
    test('gives the methods of the path, with HEAD for GET', () {
      expect(table.allowedMethods('/products'), {HttpMethod.get, HttpMethod.post, HttpMethod.head});
      expect(table.allowedMethods('/products/featured'), {HttpMethod.get, HttpMethod.patch, HttpMethod.head});
      expect(table.allowedMethods('/nothing'), isEmpty);
    });
  });

  group('build', () {
    test('keeps the routes in their sequence, and the factory makes the handler', () {
      expect(table.routes.map((r) => r.endpoint.name), routes.map((r) => r.endpoint.name));
      expect(table.routes.first.create('deps').toString(), 'FakeHandler(GetProduct handler with deps)');
      expect(table.routes.first.toString(), 'Route(GetProduct, GET /products/{productId})');
    });

    test('gives the problems of all templates, each with the name of its endpoint', () {
      final result = RouteTable.build([
        route('A', HttpMethod.get, 'a/:id'),
        route('B', HttpMethod.get, '/b/:x/:x'),
        route('C', HttpMethod.get, '/c'),
      ]);
      expect(
        result.issuesOrNull!.map((issue) => (issue.hint! as Because).reason),
        [
          'A: The template must start with "/".',
          'B: The parameter name "x" occurs more than one time.',
        ],
      );
      expect(result.issuesOrNull!.map((issue) => issue.source).toSet(), {IssueSource.internal});
    });

    test('an empty table finds nothing', () {
      final empty = RouteTable.build(<Route<Object?, String>>[]).valueOrNull!;
      expect(empty.find(HttpMethod.get, '/'), isA<RouteNotFound<String>>());
      expect(empty.routeKeys(), isEmpty);
      expect((empty.byName('GetProduct'), empty.byRouteKey('GET /')), (null, null));
    });
  });

  group('overlaps', () {
    /// The issues of [result] as text: the code, the parameters and the reason.
    List<String> problems(Checked<Object?> result) => [
      for (final issue in result.issuesOrNull!) '${issue.code} ${issue.params} ${(issue.hint! as Because).reason}',
    ];

    test('two routes with the same method and path overlap, whatever the names of the parameters', () {
      final result = RouteTable.build([
        route('GetProduct', HttpMethod.get, '/products/:productId'),
        route('UpdateProduct', HttpMethod.patch, '/products/:productId'),
        route('GetFeatured', HttpMethod.get, '/products/featured'),
        route('GetById', HttpMethod.get, '/products/:id'),
      ]);
      expect(problems(result), [
        'cadence.duplicate_item {index: 0, by: routeKey} GetById: the route GetProduct has the same method and path.',
      ]);
      expect(result.issuesOrNull!.single.source, IssueSource.internal);
    });

    test('two routes with the same name are a problem, also with different paths', () {
      final result = RouteTable.build([
        route('GetProduct', HttpMethod.get, '/products/:productId'),
        route('GetProduct', HttpMethod.get, '/v2/products/:productId'),
      ]);
      expect(problems(result), [
        'cadence.duplicate_item {index: 0, by: name} GetProduct: the route GET /products/{productId} has the same name.',
      ]);
    });

    test('build gives all problems together: templates, names and overlaps', () {
      final result = RouteTable.build([
        route('A', HttpMethod.get, '/a/:id'),
        route('B', HttpMethod.get, 'b'),
        route('A', HttpMethod.post, '/a'),
        route('C', HttpMethod.get, '/a/:other'),
        route('D', HttpMethod.get, '/a/:x/:x'),
      ]);
      expect(problems(result), [
        'cadence.invalid_format {format: pattern, name: path_template} B: The template must start with "/".',
        'cadence.duplicate_item {index: 0, by: name} A: the route GET /a/{id} has the same name.',
        'cadence.duplicate_item {index: 0, by: routeKey} C: the route A has the same method and path.',
        'cadence.invalid_format {format: pattern, name: path_template} D: The parameter name "x" occurs more than one time.',
      ]);
    });
  });

  group('versions', () {
    const v1 = ApiVersion.major(1);
    const v2 = ApiVersion.major(2);
    const v3 = ApiVersion.major(3);
    final versioned = RouteTable.build([
      route(
        'SearchV1',
        HttpMethod.get,
        '/search',
        versions: const Versions.range(from: v1, until: v2),
      ),
      route('Search', HttpMethod.get, '/search', versions: const Versions.from(v2)),
      route('Refund', HttpMethod.post, '/search', versions: const Versions.from(v3)),
      route(
        'Legacy',
        HttpMethod.get,
        '/legacy',
        versions: const Versions.range(from: v1, until: v3),
      ),
    ]).valueOrNull!;

    String findIn(ApiVersion version, HttpMethod method, String path) =>
        switch (versioned.find(method, path, version: version)) {
          RouteMatched(:final route) => route.endpoint.name,
          RouteNotFound() => '404',
          RouteNotInVersion() => '404 in this version',
          RouteMethodNotAllowed(:final allowHeader) => '405 $allowHeader',
        };

    test('find uses only the routes that serve the version', () {
      expect(
        [
          findIn(v1, HttpMethod.get, '/search'),
          findIn(v2, HttpMethod.get, '/search'),
          findIn(v3, HttpMethod.get, '/search'),
          findIn(v2, HttpMethod.post, '/search'),
          findIn(v3, HttpMethod.post, '/search'),
          findIn(v3, HttpMethod.get, '/legacy'),
          findIn(v3, HttpMethod.get, '/nothing'),
        ],
        ['SearchV1', 'Search', 'Search', '405 GET, HEAD', 'Refund', '404 in this version', '404'],
      );
      expect(switch (versioned.find(HttpMethod.get, '/search')) {
        RouteMatched(:final route) => route.endpoint.name,
        RouteNotFound() || RouteNotInVersion() || RouteMethodNotAllowed() => null,
      }, 'SearchV1');
    });

    test('allowedMethods and availableIn follow the versions', () {
      expect(versioned.allowedMethods('/search', version: v2), {HttpMethod.get, HttpMethod.head});
      expect(versioned.allowedMethods('/search', version: v3), {HttpMethod.get, HttpMethod.head, HttpMethod.post});
      expect(versioned.allowedMethods('/legacy', version: v3), isEmpty);
      expect(versioned.availableIn('/legacy', [v1, v2, v3]), [v1, v2]);
      expect(versioned.availableIn('/search', [v1, v2, v3], method: HttpMethod.post), [v3]);
    });

    test('build fails for two routes with the same method and path, and versions that overlap', () {
      final issues = RouteTable.build([
        route(
          'A',
          HttpMethod.get,
          '/a',
          versions: const Versions.range(from: v1, until: v3),
        ),
        route('B', HttpMethod.get, '/a', versions: const Versions.from(v2)),
        route(
          'C',
          HttpMethod.get,
          '/c',
          versions: const Versions.range(from: v1, until: v2),
        ),
        route('D', HttpMethod.get, '/c', versions: const Versions.from(v2)),
      ]).issuesOrNull!;
      expect(issues.map((issue) => (issue.hint! as Because).reason), [
        'B: the route A has the same method and path, and versions that overlap.',
      ]);
    });
  });

  group('route keys', () {
    test('routeKeys gives the key of each route, in the sequence of the routes', () {
      expect(table.routeKeys(), [
        'GET /products/{productId}',
        'PATCH /products/{productId}',
        'GET /products/featured',
        'GET /products',
        'POST /products',
        'GET /orders/{orderId}/lines/{lineId}',
        'GET /orders/mine/lines/{lineId}',
        'HEAD /tags/{tag}',
        'GET /tags/{tag}',
        'GET /tags/new',
      ]);
    });

    for (final (key, name) in [
      ('PATCH /products/{productId}', 'UpdateProduct'),
      ('GET /products/featured', 'GetFeatured'),
    ]) {
      test('byRouteKey finds $name by the key $key', () {
        expect(table.byRouteKey(key)?.endpoint.name, name);
      });
    }

    for (final key in ['GET /products/:productId', 'GET /products/{id}', 'get /products', r'$default', '']) {
      test('byRouteKey finds nothing for the key "$key"', () {
        expect(table.byRouteKey(key), isNull);
      });
    }

    test('byName finds the route with the endpoint name, and nothing for another name', () {
      expect(table.byName('GetLine')?.endpoint.path, '/orders/:orderId/lines/:lineId');
      expect(table.byName('getLine'), isNull);
      expect(table.byName(''), isNull);
    });
  });

  group('one split for each path', () {
    final fileRoutes = [
      route('GetFile', HttpMethod.get, '/files/:name'),
      route('GetInFolder', HttpMethod.get, '/files/:folder/:name'),
      route('GetDocs', HttpMethod.get, '/files/my docs'),
      route('GetReadme', HttpMethod.get, '/:folder/readme'),
      route('GetFilesOf', HttpMethod.get, '/files/:folder/all'),
    ];
    final files = RouteTable.build(fileRoutes).valueOrNull!;
    final reversed = RouteTable.build(fileRoutes.reversed.toList()).valueOrNull!;
    String name(String path) => describe(files.find(HttpMethod.get, path));

    test('a path matches only the templates with its number of segments', () {
      expect(name('/files/a'), 'GetFile {name: a}');
      expect(name('/files/a/b'), 'GetInFolder {folder: a, name: b}');
      expect(name('/files/a/b/c'), '404');
    });

    test('an encoded slash does not make a path match a template with more segments', () {
      expect(name('/files/a%2Fb'), 'GetFile {name: a/b}');
      expect(name('/files/my%20docs'), 'GetDocs {}');
    });

    test('a segment that does not decode makes no route of its length match', () {
      expect(name('/files/%zz'), '404');
      expect(name('/files/%FF/b'), '404');
      expect(files.allowedMethods('/files/%zz'), isEmpty);
    });

    for (final (path, found) in [
      ('/files/readme', 'GetFile {name: readme}'),
      ('/docs/readme', 'GetReadme {folder: docs}'),
      ('/files/readme/all', 'GetFilesOf {folder: readme}'),
      ('/files/x/all', 'GetFilesOf {folder: x}'),
    ]) {
      test('among templates of one length, the first literal wins for $path', () {
        expect(name(path), found);
      });
    }

    for (final path in ['/files/readme', '/docs/readme', '/files/my%20docs', '/files/readme/all']) {
      test('the reversed sequence of the routes finds the same route for $path', () {
        expect(describe(reversed.find(HttpMethod.get, path)), name(path));
      });
    }

    test('a path that does not start with a slash matches nothing', () {
      expect(name('files/a'), '404');
      expect(files.allowedMethods('files/a'), isEmpty);
    });

    for (final path in ['/products', '/products/featured', '/tags/new', '/nothing', '/products/%zz']) {
      test('matches of $path gives the same answers as find, allowedMethods and availableIn', () {
        final matches = table.matches(path);

        expect(matches.allowedMethods(), table.allowedMethods(path));
        expect(matches.availableIn(const [.major(1)]), table.availableIn(path, const [.major(1)]));
        expect(describe(matches.find(HttpMethod.head)), describe(table.find(HttpMethod.head, path)));
      });
    }

    group('500 routes', () {
      final many = RouteTable.build([
        for (var index = 0; index < 500; index++) route('Get$index', HttpMethod.get, '/res$index/:id/sub/:sub'),
      ]).valueOrNull!;

      test('find nothing for a path of 4,000 segments', () {
        expect(many.find(HttpMethod.get, '/a' * 4000), isA<RouteNotFound<String>>());
        expect(many.allowedMethods('/a' * 4000), isEmpty);
      });

      test('find the last route by an encoded path', () {
        expect(many.find(HttpMethod.get, '/res499/%70%31/sub/%73%31'), isA<RouteMatched<String>>());
      });
    });
  });
}
