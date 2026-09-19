import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:test/test.dart';

Checked<String> readNothing(RequestReader r) => r.build(() => '');

const incoming = RequestContract<String>(name: 'Incoming', read: readNothing);

Route<Object?, String> route(String name, HttpMethod method, String path) => Route.of(
  Endpoint<String>(
    name: name,
    method: method,
    path: path,
    incoming: incoming,
    authentication: Authentication.none,
    responses: const {},
  ),
  (deps) => '$name handler with $deps',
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
];

final table = RouteTable.build(routes).valueOrNull!;

/// The result as text: the name of the endpoint with the parameters, `404`, or `405` with `Allow`.
String find(HttpMethod method, String path) => switch (table.find(method, path)) {
  RouteMatched(:final route, :final parameters) => '${route.endpoint.name} $parameters',
  RouteNotFound() => '404',
  MethodNotAllowed(:final allowHeader) => '405 $allowHeader',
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
      expect(table.routes.first.create('deps'), 'GetProduct handler with deps');
      expect(table.routes.first.toString(), 'Route(GetProduct, GET /products/{productId})');
    });

    test('gives the problems of all templates, each with the name of its endpoint', () {
      final result = RouteTable.build([
        route('A', HttpMethod.get, 'a/:id'),
        route('B', HttpMethod.get, '/b/:x/:x'),
        route('C', HttpMethod.get, '/c'),
      ]);
      expect(
        [for (final issue in result.issuesOrNull!) (issue.hint! as Because).reason],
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
    });
  });
}
