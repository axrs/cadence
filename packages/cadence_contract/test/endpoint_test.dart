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

final class SkuTaken extends DomainIssue {
  const SkuTaken();

  static const info = IssueInfo<SkuTaken>('shop.sku_taken', status: 409);

  @override
  IssueInfo<SkuTaken> get descriptor => info;

  @override
  Map<String, Object?> get params => const {};
}

final class UnknownSupplier extends DomainIssue {
  const UnknownSupplier();

  static const info = IssueInfo<UnknownSupplier>('shop.unknown_supplier', status: 400);

  @override
  IssueInfo<UnknownSupplier> get descriptor => info;

  @override
  Map<String, Object?> get params => const {};
}

/// A shared set of gate kinds.
const productWriteAccess = {Forbidden.info};

const getProduct = Endpoint<String>(
  name: 'GetProduct',
  method: HttpMethod.get,
  path: '/products/:productId',
  incoming: incomingGetProduct,
  authentication: Authentication.none,
  description: 'Fetch one published product.',
  tags: ['products'],
  responses: {
    200: ResponseSpec.of(OutgoingProduct.contract, headers: {'etag', 'last-modified'}),
    304: ResponseSpec.empty(headers: {'etag'}),
  },
);

const methodResponses = {200: ResponseSpec.of(OutgoingProduct.contract)};
const methodPath = '/products/:productId';

// Each row: the endpoint, and its method.
const methodTable = <(Endpoint<String>, HttpMethod)>[
  (
    Endpoint.get(
      methodPath,
      name: 'A',
      incoming: incomingGetProduct,
      authentication: Authentication.none,
      responses: methodResponses,
    ),
    HttpMethod.get,
  ),
  (
    Endpoint.head(
      methodPath,
      name: 'A',
      incoming: incomingGetProduct,
      authentication: Authentication.none,
      responses: methodResponses,
    ),
    HttpMethod.head,
  ),
  (
    Endpoint.query(
      methodPath,
      name: 'A',
      incoming: incomingGetProduct,
      authentication: Authentication.none,
      responses: methodResponses,
    ),
    HttpMethod.query,
  ),
  (
    Endpoint.post(
      methodPath,
      name: 'A',
      incoming: incomingGetProduct,
      authentication: Authentication.none,
      idempotency: Idempotency.notApplicable(reason: 'a test'),
      responses: methodResponses,
    ),
    HttpMethod.post,
  ),
  (
    Endpoint.patch(
      methodPath,
      name: 'A',
      incoming: incomingGetProduct,
      authentication: Authentication.none,
      idempotency: Idempotency.notApplicable(reason: 'a test'),
      responses: methodResponses,
    ),
    HttpMethod.patch,
  ),
  (
    Endpoint.put(
      methodPath,
      name: 'A',
      incoming: incomingGetProduct,
      authentication: Authentication.none,
      responses: methodResponses,
    ),
    HttpMethod.put,
  ),
  (
    Endpoint.delete(
      methodPath,
      name: 'A',
      incoming: incomingGetProduct,
      authentication: Authentication.none,
      responses: methodResponses,
    ),
    HttpMethod.delete,
  ),
];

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
        authentication: Authentication.none,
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
        authentication: Authentication.none,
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
    const responses = methodResponses;
    const path = methodPath;
    const table = methodTable;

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
        authentication: Authentication.none,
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

  group('authentication, access and preconditions', () {
    test('the defaults: no access requirements and no preconditions', () {
      expect(getProduct.authentication, Authentication.none);
      expect(getProduct.access, same(Access.none));
      expect(getProduct.access.isNone, isTrue);
      expect(getProduct.preconditions, Preconditions.none);
    });

    test('the CreateRefund endpoint keeps its access and preconditions', () {
      const createRefund = Endpoint<String>.post(
        '/shops/:shopId/orders/:orderId/refunds',
        name: 'CreateRefund',
        incoming: incomingGetProduct,
        authentication: Authentication.required,
        access: Access(scopes: {'refunds:write'}, permissions: {'refunds.create'}, feature: 'refunds_api'),
        preconditions: Preconditions.ifMatchRequired,
        idempotency: Idempotency.required(),
        responses: {
          201: ResponseSpec.of(OutgoingProduct.contract, headers: {'location', 'etag'}),
        },
      );
      expect(createRefund.authentication, Authentication.required);
      expect(createRefund.access.scopes, {'refunds:write'});
      expect(createRefund.access.permissions, {'refunds.create'});
      expect((createRefund.access.feature, createRefund.access.isNone), ('refunds_api', false));
      expect(createRefund.preconditions, Preconditions.ifMatchRequired);
    });

    test('credentials and freshAuth', () {
      const access = Access(credentials: {CredentialKind.user}, freshAuth: Duration(minutes: 10));
      expect(access.credentials, {CredentialKind.user});
      expect(access.freshAuth, const Duration(minutes: 10));
      expect(access.isNone, isFalse);
    });

    test('put requires If-Match by default, and the other methods do not', () {
      const put = Endpoint<String>.put(
        '/products/:productId',
        name: 'ReplaceProduct',
        incoming: incomingGetProduct,
        authentication: Authentication.required,
        responses: {},
      );
      expect(put.preconditions, Preconditions.ifMatchRequired);
      const relaxed = Endpoint<String>.put(
        '/products/:productId',
        name: 'ReplaceProduct',
        incoming: incomingGetProduct,
        authentication: Authentication.required,
        preconditions: Preconditions.none,
        responses: {},
      );
      expect(relaxed.preconditions, Preconditions.none);
      for (final (endpoint, _) in methodTable) {
        if (endpoint.method != HttpMethod.put) expect(endpoint.preconditions, Preconditions.none);
      }
    });
  });

  group('idempotency, body limit and consumes', () {
    test('required and optional have the default header and retention', () {
      const required = Idempotency.required();
      expect(
        (required.mode, required.header, required.retention),
        (
          IdempotencyMode.required,
          'idempotency-key',
          const Duration(hours: 24),
        ),
      );
      expect((required.usesKeys, required.reason), (true, null));
      const optional = Idempotency.optional(header: 'x-request-key', retention: Duration(hours: 1));
      expect(
        (optional.mode, optional.header, optional.retention),
        (
          IdempotencyMode.optional,
          'x-request-key',
          const Duration(hours: 1),
        ),
      );
      expect(optional.usesKeys, isTrue);
    });

    test('the key comes from the header by default, or from the source that the declaration gives', () {
      const byHeader = Idempotency.required(header: 'X-Request-Key');
      expect(byHeader.key, isA<HeaderKeySource>().having((source) => source.name, 'name', 'X-Request-Key'));
      expect(byHeader.key.at.pointer, '/header/x-request-key');
      const byBody = Idempotency.required(key: IdempotencyKeySource.body('id'), retention: Duration(days: 7));
      expect(byBody.key.at.pointer, '/body/id');
      expect(byBody.toString(), 'Idempotency.required(body id, 168:00:00.000000)');
      expect(const Idempotency.required().toString(), contains('idempotency-key'));
    });

    test('notApplicable keeps its reason, and uses no keys', () {
      const search = Idempotency.notApplicable(reason: 'a search');
      expect((search.mode, search.reason, search.usesKeys), (IdempotencyMode.notApplicable, 'a search', false));
      expect(search.toString(), 'Idempotency.notApplicable(a search)');
      expect((Idempotency.none.usesKeys, Idempotency.none.toString()), (false, 'Idempotency.none'));
    });

    test('get, head, put and delete use no keys by default; post and patch keep their declaration', () {
      for (final (endpoint, method) in methodTable) {
        final expected = switch (method) {
          HttpMethod.post || HttpMethod.patch => IdempotencyMode.notApplicable,
          _ => IdempotencyMode.none,
        };
        expect(endpoint.idempotency.mode, expected, reason: method.value);
        expect((endpoint.maxBodyBytes, endpoint.consumes), (null, null), reason: method.value);
      }
    });

    test('the CreateProduct endpoint keeps the body limit and the media types', () {
      const createProduct = Endpoint<String>.post(
        '/products',
        name: 'CreateProduct',
        incoming: incomingGetProduct,
        authentication: Authentication.required,
        idempotency: Idempotency.optional(),
        maxBodyBytes: 64 * 1024,
        consumes: {'application/json'},
        responses: {
          201: ResponseSpec.of(OutgoingProduct.contract, headers: {'location'}),
        },
      );
      expect(createProduct.idempotency.mode, IdempotencyMode.optional);
      expect(createProduct.maxBodyBytes, 65536);
      expect(createProduct.consumes, {'application/json'});
    });
  });

  group('issues', () {
    test('an endpoint declares no issues by default', () {
      expect(getProduct.issues, isEmpty);
      for (final (endpoint, method) in methodTable) {
        expect(endpoint.issues, isEmpty, reason: method.value);
      }
    });

    test('the CreateProduct endpoint lists its domain and gate kinds, with a shared set', () {
      const createProduct = Endpoint<String>.post(
        '/products',
        name: 'CreateProduct',
        incoming: incomingGetProduct,
        authentication: Authentication.required,
        idempotency: Idempotency.optional(),
        responses: {
          201: ResponseSpec.of(OutgoingProduct.contract, headers: {'location'}),
        },
        issues: {SkuTaken.info, UnknownSupplier.info, ...productWriteAccess},
      );
      expect(createProduct.issues, {SkuTaken.info, UnknownSupplier.info, Forbidden.info});
      expect(createProduct.issues.map((info) => (info.code, info.status)), [
        ('shop.sku_taken', 409),
        ('shop.unknown_supplier', 400),
        ('cadence.forbidden', 403),
      ]);
    });

    test('each method constructor takes issues', () {
      const delete = Endpoint<String>.delete(
        '/products/:productId',
        name: 'DeleteProduct',
        incoming: incomingGetProduct,
        authentication: Authentication.required,
        responses: {204: ResponseSpec.empty()},
        issues: {SkuTaken.info},
      );
      expect(delete.issues, {SkuTaken.info});
    });
  });

  test('HttpMethod is in the contract package, so an endpoint can name its method', () {
    expect(HttpMethod.get.value, 'GET');
    expect(const HttpMethod('PURGE').value, 'PURGE');
  });
}
