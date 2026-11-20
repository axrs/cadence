import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:test/test.dart';

/// A product of the tests.
typedef MockProduct = ({String id, String name});

/// The endpoints, the routes and the helpers of the tests.
abstract final class MockAppTest {
  /// The contract of a product.
  static const product = Contract<MockProduct>(name: 'MockProduct', schema: ObjectRule(_read), toData: _toData);

  static Checked<MockProduct> _read(ObjectReader f) {
    final id = f.required('id', const TextRule(minLength: 1, maxLength: 20));
    final name = f.required('name', const TextRule(minLength: 1, maxLength: 40));
    return f.build(() => (id: id.value, name: name.value));
  }

  static Map<String, Object?> _toData(MockProduct value) => {'id': value.id, 'name': value.name};

  static Checked<String> _readId(RequestReader r) {
    final id = r.path('productId', const TextRule(minLength: 1, maxLength: 20));
    return r.build(() => id.value);
  }

  static Checked<MockProduct> _readCreate(RequestReader r) {
    final body = r.body(const ObjectRule<MockProduct>(_read));
    return r.build(() => body.value);
  }

  /// `GET /products/:productId`, with a named example.
  static const getProduct = Endpoint.get(
    '/products/:productId',
    name: 'GetProduct',
    incoming: RequestContract(name: 'IncomingGetProduct', read: _readId),
    authentication: .none,
    responses: {
      200: ResponseSpec.of(
        product,
        examples: {
          'lamp': {'id': 'prd_1', 'name': 'Lamp'},
        },
      ),
    },
    issues: {NotFound.info},
  );

  /// `POST /products`, with no example, so the mock gives a sample.
  static const createProduct = Endpoint.post(
    '/products',
    name: 'CreateProduct',
    incoming: RequestContract(name: 'IncomingCreateProduct', read: _readCreate, body: .required),
    authentication: .none,
    idempotency: Idempotency.notApplicable(reason: 'a test'),
    responses: {201: ResponseSpec.of(product)},
  );

  /// `DELETE /products/:productId`, with no body.
  static const deleteProduct = Endpoint.delete(
    '/products/:productId',
    name: 'DeleteProduct',
    incoming: RequestContract(name: 'IncomingDeleteProduct', read: _readId),
    authentication: .none,
    idempotency: Idempotency.notApplicable(reason: 'a test'),
    responses: {204: ResponseSpec.empty()},
  );

  /// `PUT /products/:productId`. A `PUT` needs `If-Match` by default.
  static const updateProduct = Endpoint.put(
    '/products/:productId',
    name: 'UpdateProduct',
    incoming: RequestContract(name: 'IncomingUpdateProduct', read: _readId),
    authentication: .none,
    responses: {204: ResponseSpec.empty()},
  );

  /// A handler that the mock must not call.
  static ApiHandler<I> real<I>(String _) => throw StateError('the real handler ran');

  /// The routes of the real app.
  static const routes = <Route<Object?, String>>[
    Route<String, String>.of(getProduct, real),
    Route<MockProduct, String>.of(createProduct, real),
    Route<String, String>.of(deleteProduct, real),
  ];

  /// Builds the real app with the [routes].
  static App<String, String> build(List<Route<Object?, String>> list) => App.build(
    routes: list,
    root: 'root',
    observability: const Observability(logs: LogPolicy(outputs: [])),
  ).valueOrNull!;

  /// Gives the mock of the real app, with the seed 7.
  static App<String, String> mock() => mockApp(build(routes), seed: 7).valueOrNull!;

  /// Sends the [request] to the [app].
  static Future<MkResponse> send(App<String, String> app, MkRequest request) async {
    final raw = request.toRaw(codecs: app.codecs, versions: app.versions, requestId: 'req_1').valueOrNull!;
    return MkResponse.read(await app.handle(raw), codecs: app.codecs, namespace: app.namespace);
  }
}

void main() {
  final mock = MockAppTest.mock();

  test('a route with an example gives the first example', () async {
    final res = await MockAppTest.send(mock, MkRequest.get('/products/prd_9'));
    expect(res, allOf(hasStatus(200), hasData({'id': 'prd_1', 'name': 'Lamp'})));
  });

  test('a route with no example gives a sample of its contract, and the same seed gives the same sample', () async {
    final request = MkRequest.post('/products', data: {'id': 'prd_2', 'name': 'Desk'});
    final first = await MockAppTest.send(mock, request);
    expect(first, hasStatus(201));
    expect(MockAppTest.product.parse(first.data), isA<Pass<MockProduct>>());
    final again = await MockAppTest.send(MockAppTest.mock(), request);
    expect(again.data, first.data);
  });

  test('a response with no body gives its status', () async {
    expect(await MockAppTest.send(mock, MkRequest(HttpMethod.delete, '/products/prd_1')), hasStatus(204));
  });

  test('an endpoint with preconditions takes the tag of If-Match as the current tag, and needs a tag', () async {
    const update = MockAppTest.updateProduct;
    expect(update.preconditions, Preconditions.ifMatchRequired);
    final app = mockApp(MockAppTest.build([const Route<String, String>.of(update, MockAppTest.real)])).valueOrNull!;
    final request = MkRequest(HttpMethod.put, '/products/prd_1');
    expect(await MockAppTest.send(app, request.header('if-match', '"7"')), hasStatus(204));
    expect(await MockAppTest.send(app, request.header('if-match', '*')), hasStatus(204));
    expect(await MockAppTest.send(app, request), hasStatus(428));
  });

  test('a wrong request gets 422 from its contract, as from the real app', () async {
    final res = await MockAppTest.send(mock, MkRequest.post('/products', data: {'id': ''}));
    expect(res, hasStatus(422));
  });

  test('a contract that the sampler cannot sample fails the mock with an issue for each route', () {
    const code = Contract<String>(
      name: 'Code',
      schema: TextRule(pattern: r'^[A-Z]{3}\d$', patternName: 'code'),
      toData: _same,
    );
    const getCode = Endpoint.get(
      '/code',
      name: 'GetCode',
      incoming: RequestContract(name: 'IncomingGetCode', read: _none),
      authentication: .none,
      responses: {200: ResponseSpec.of(code)},
    );
    final app = MockAppTest.build([...MockAppTest.routes, const Route<String, String>.of(getCode, MockAppTest.real)]);
    final issues = (mockApp(app) as Fail<App<String, String>>).issues;
    expect(
      [for (final issue in issues) (issue.code, '${issue.at}'.contains('GetCode'))],
      [('cadence.no_sample', true)],
    );
  });

  group('Prefer', () {
    Future<MkResponse> get(String prefer) =>
        MockAppTest.send(mock, MkRequest.get('/products/prd_1').header('prefer', prefer));

    test('code= gives a documented problem status with its issue kind', () async {
      expect(await get('code=404'), hasProblem(status: 404, issues: [hasIssue(code: 'cadence.not_found')]));
    });

    test('code= gives a documented success status of the endpoint', () async {
      final res = await MockAppTest.send(
        mock,
        MkRequest.post('/products', data: {'id': 'prd_2', 'name': 'Desk'}).header('prefer', 'code=201'),
      );
      expect(res, hasStatus(201));
    });

    test('an undocumented status gives 400 with the documented statuses', () async {
      final res = await get('code=500');
      expect(
        res,
        hasProblem(
          status: 400,
          issues: [hasIssue(code: 'cadence.malformed', hint: containsPair('because', contains('200, 404')))],
        ),
      );
    });

    test('example= gives the named example, and an unknown name gives 400 with the names', () async {
      expect(await get('example="lamp"'), hasData({'id': 'prd_1', 'name': 'Lamp'}));
      final unknown = await get('example=chair');
      expect(
        unknown,
        hasProblem(
          status: 400,
          issues: [hasIssue(code: 'cadence.malformed', hint: containsPair('because', contains('lamp')))],
        ),
      );
    });
  });

  test('a hidden route keeps its real handler', () async {
    final app = MockAppTest.build([
      ...MockAppTest.routes,
      ...openApiRoutes(MockAppTest.routes, title: 'mock'),
    ]);
    final res = await MockAppTest.send(mockApp(app).valueOrNull!, MkRequest.get('/openapi.json'));
    expect(res, allOf(hasStatus(200), hasData(containsPair('openapi', '3.1.0'))));
  });

  test('mapRoutes refuses a route with an other endpoint name', () {
    final app = MockAppTest.build(MockAppTest.routes);
    final renamed = app.mapRoutes(
      (route) => route.endpoint.name == 'GetProduct'
          ? const Route<String, String>.of(MockAppTest.deleteProduct, MockAppTest.real)
          : route,
    );
    expect(renamed, isA<Fail<App<String, String>>>());
  });
}

String _same(String value) => value;

Checked<String> _none(RequestReader r) => r.build(() => '');
