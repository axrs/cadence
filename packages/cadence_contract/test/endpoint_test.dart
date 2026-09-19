import 'package:cadence_contract/cadence_contract.dart';
import 'package:test/test.dart';

final class OutgoingProduct {
  const OutgoingProduct(this.id);
  final String id;

  static const contract = Contract<OutgoingProduct>(
    name: 'OutgoingProduct',
    schema: ObjectRule(_read),
    toData: _toData,
  );

  static Checked<OutgoingProduct> _read(ObjectReader f) {
    final id = f.required('id', const TextRule());
    return f.build(() => OutgoingProduct(id()));
  }

  static Object? _toData(OutgoingProduct p) => {'id': p.id};
}

Checked<String> readProductId(RequestReader r) {
  final id = r.path('productId', const TextRule(pattern: r'^prd_', patternName: 'product_id'));
  return r.build(id.call);
}

const incomingGetProduct = RequestContract<String>(name: 'IncomingGetProduct', read: readProductId);

const getProduct = Endpoint<String>(
  name: 'GetProduct',
  method: HttpMethod.get,
  path: '/products/:productId',
  incoming: incomingGetProduct,
  description: 'Fetch one published product.',
  tags: ['products'],
  responses: {
    200: ResponseSpec.of(OutgoingProduct.contract, headers: {'etag', 'last-modified'}),
    304: ResponseSpec.empty(headers: {'etag'}),
  },
);

void main() {
  group('Endpoint', () {
    test('keeps the declaration', () {
      expect(
        (getProduct.name, getProduct.method, getProduct.path),
        (
          'GetProduct',
          HttpMethod.get,
          '/products/:productId',
        ),
      );
      expect(getProduct.incoming, same(incomingGetProduct));
      expect(getProduct.responses.keys, [200, 304]);
      expect(getProduct.description, 'Fetch one published product.');
      expect(getProduct.tags, ['products']);
    });

    test('the route key has the API Gateway form', () {
      expect(getProduct.routeKey, 'GET /products/{productId}');
      const nested = Endpoint<String>(
        name: 'GetLine',
        method: HttpMethod.delete,
        path: '/orders/:orderId/lines/:lineId',
        incoming: incomingGetProduct,
        responses: {204: ResponseSpec.empty()},
      );
      expect(nested.routeKey, 'DELETE /orders/{orderId}/lines/{lineId}');
      expect(nested.pathParameters, ['orderId', 'lineId']);
      expect(getProduct.toString(), 'Endpoint(GetProduct, GET /products/{productId})');
    });

    test('a path with no parameters', () {
      const list = Endpoint<String>(
        name: 'ListProducts',
        method: HttpMethod.get,
        path: '/products',
        incoming: incomingGetProduct,
        responses: {},
      );
      expect(list.routeKey, 'GET /products');
      expect(list.pathParameters, isEmpty);
    });

    test('the incoming contract reads the path', () {
      expect(getProduct.incoming.parse(const RequestParts(path: {'productId': 'prd_1'})).valueOrNull, 'prd_1');
    });
  });

  group('ResponseSpec', () {
    test('of has the contract, the headers and the name', () {
      const spec = ResponseSpec.of(OutgoingProduct.contract, headers: {'etag'}, name: 'ProductFound');
      expect(spec.contract, same(OutgoingProduct.contract));
      expect(spec.headers, {'etag'});
      expect((spec.name, spec.isProblem), ('ProductFound', false));
      expect(spec.toString(), 'ResponseSpec.of(OutgoingProduct)');
    });

    test('empty has no contract', () {
      const spec = ResponseSpec.empty(headers: {'etag'});
      expect((spec.contract, spec.name), (null, null));
      expect(spec.headers, {'etag'});
      expect(spec.toString(), 'ResponseSpec.empty()');
    });

    test('problem has the issue kinds', () {
      const spec = ResponseSpec.problem(issues: {Conflict.info});
      expect((spec.contract, spec.isProblem), (null, true));
      expect(spec.issues, {Conflict.info});
      expect(spec.toString(), 'ResponseSpec.problem(cadence.conflict)');
    });
  });

  group('method constructors', () {
    const responses = {200: ResponseSpec.of(OutgoingProduct.contract)};
    const path = '/products/:productId';

    // Each row: the endpoint, and its method.
    const table = <(Endpoint<String>, HttpMethod)>[
      (Endpoint.get(path, name: 'A', incoming: incomingGetProduct, responses: responses), HttpMethod.get),
      (Endpoint.head(path, name: 'A', incoming: incomingGetProduct, responses: responses), HttpMethod.head),
      (Endpoint.post(path, name: 'A', incoming: incomingGetProduct, responses: responses), HttpMethod.post),
      (Endpoint.patch(path, name: 'A', incoming: incomingGetProduct, responses: responses), HttpMethod.patch),
      (Endpoint.put(path, name: 'A', incoming: incomingGetProduct, responses: responses), HttpMethod.put),
      (Endpoint.delete(path, name: 'A', incoming: incomingGetProduct, responses: responses), HttpMethod.delete),
    ];

    for (final (endpoint, method) in table) {
      test('${method.value} sets the method, and keeps the other fields', () {
        expect(endpoint.method, method);
        expect((endpoint.path, endpoint.name, endpoint.incoming), (path, 'A', incomingGetProduct));
        expect(endpoint.responses, same(responses));
        expect(endpoint.routeKey, '${method.value} /products/{productId}');
      });
    }

    test('the GetProduct endpoint, with get', () {
      const endpoint = Endpoint<String>.get(
        '/products/:productId',
        name: 'GetProduct',
        incoming: incomingGetProduct,
        description: 'Fetch one published product.',
        tags: ['products'],
        responses: {
          200: ResponseSpec.of(OutgoingProduct.contract, headers: {'etag', 'last-modified'}),
          304: ResponseSpec.empty(headers: {'etag'}),
        },
      );
      expect(endpoint.routeKey, getProduct.routeKey);
      expect(endpoint.description, getProduct.description);
      expect(endpoint.tags, ['products']);
      expect(endpoint.responses.keys, getProduct.responses.keys);
    });
  });

  test('HttpMethod is in the contract package, so an endpoint can name its method', () {
    expect(HttpMethod.get.value, 'GET');
    expect(const HttpMethod('PURGE').value, 'PURGE');
  });
}
