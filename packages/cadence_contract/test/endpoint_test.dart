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
    return f.build(() => OutgoingProduct(id.value));
  }

  static Object? _toData(OutgoingProduct p) => {'id': p.id};
}

Checked<String> readProductId(RequestReader r) {
  final id = r.path('productId', const TextRule(pattern: r'^prd_', patternName: 'product_id'));
  return r.build(() => id.value);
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
  authentication: .none,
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
      authentication: .none,
      responses: methodResponses,
    ),
    HttpMethod.get,
  ),
  (
    Endpoint.head(
      methodPath,
      name: 'A',
      incoming: incomingGetProduct,
      authentication: .none,
      responses: methodResponses,
    ),
    HttpMethod.head,
  ),
  (
    Endpoint.query(
      methodPath,
      name: 'A',
      incoming: incomingGetProduct,
      authentication: .none,
      responses: methodResponses,
    ),
    HttpMethod.query,
  ),
  (
    Endpoint.post(
      methodPath,
      name: 'A',
      incoming: incomingGetProduct,
      authentication: .none,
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
      authentication: .none,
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
      authentication: .none,
      responses: methodResponses,
    ),
    HttpMethod.put,
  ),
  (
    Endpoint.delete(
      methodPath,
      name: 'A',
      incoming: incomingGetProduct,
      authentication: .none,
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
        authentication: .none,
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
        authentication: .none,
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
        authentication: .none,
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
        authentication: .required,
        access: Access(scopes: {'refunds:write'}, permissions: {'refunds.create'}, feature: 'refunds_api'),
        preconditions: .ifMatchRequired,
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
      const access = Access(credentials: {.user}, freshAuth: Duration(minutes: 10));
      expect(access.credentials, {CredentialKind.user});
      expect(access.freshAuth, const Duration(minutes: 10));
      expect(access.isNone, isFalse);
    });

    test('put requires If-Match by default', () {
      const put = Endpoint<String>.put(
        '/products/:productId',
        name: 'ReplaceProduct',
        incoming: incomingGetProduct,
        authentication: .required,
        responses: {},
      );
      expect(put.preconditions, Preconditions.ifMatchRequired);
    });

    test('put keeps the preconditions that the declaration gives', () {
      const relaxed = Endpoint<String>.put(
        '/products/:productId',
        name: 'ReplaceProduct',
        incoming: incomingGetProduct,
        authentication: .required,
        preconditions: .none,
        responses: {},
      );
      expect(relaxed.preconditions, Preconditions.none);
    });

    for (final (endpoint, method) in methodTable.where((entry) => entry.$2 != HttpMethod.put)) {
      test('${method.value} requires no precondition by default', () {
        expect(endpoint.preconditions, Preconditions.none);
      });
    }
  });

  group('idempotency, body limit and consumes', () {
    test('required has the default header and retention', () {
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
    });

    test('optional keeps the header and the retention that the declaration gives', () {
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

    test('the key comes from the header by default', () {
      const byHeader = Idempotency.required(header: 'X-Request-Key');
      expect(byHeader.key, isA<HeaderKeySource>().having((source) => source.name, 'name', 'X-Request-Key'));
      expect(byHeader.key.at.pointer, '/header/x-request-key');
    });

    test('the key comes from the source that the declaration gives', () {
      const byBody = Idempotency.required(key: IdempotencyKeySource.body('id'), retention: Duration(days: 7));
      expect(byBody.key.at.pointer, '/body/id');
    });

    test('toString gives the source of the key and the retention', () {
      const byBody = Idempotency.required(key: IdempotencyKeySource.body('id'), retention: Duration(days: 7));
      expect(byBody.toString(), 'Idempotency.required(body id, 168:00:00.000000)');
      expect(const Idempotency.required().toString(), contains('idempotency-key'));
    });

    test('notApplicable keeps its reason, and uses no keys', () {
      const search = Idempotency.notApplicable(reason: 'a search');
      expect((search.mode, search.reason, search.usesKeys), (IdempotencyMode.notApplicable, 'a search', false));
      expect(search.toString(), 'Idempotency.notApplicable(a search)');
    });

    test('none uses no keys', () {
      expect((Idempotency.none.usesKeys, Idempotency.none.toString()), (false, 'Idempotency.none'));
    });

    for (final (endpoint, method) in methodTable) {
      final (mode, consumes) = switch (method) {
        HttpMethod.post => (IdempotencyMode.notApplicable, null),
        HttpMethod.patch => (IdempotencyMode.notApplicable, Endpoint.mergePatch),
        _ => (IdempotencyMode.none, null),
      };

      test('${method.value} has the idempotency ${mode.name} of its declaration or default', () {
        expect(endpoint.idempotency.mode, mode);
      });

      test('${method.value} has no body limit, and consumes ${consumes ?? 'any media type'}', () {
        expect((endpoint.maxBodyBytes, endpoint.consumes), (null, consumes));
      });
    }

    test('the CreateProduct endpoint keeps the body limit and the media types', () {
      const createProduct = Endpoint<String>.post(
        '/products',
        name: 'CreateProduct',
        incoming: incomingGetProduct,
        authentication: .required,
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
    });

    for (final (endpoint, method) in methodTable) {
      test('${method.value} declares no issues by default', () {
        expect(endpoint.issues, isEmpty);
      });
    }

    test('the CreateProduct endpoint lists its domain and gate kinds, with a shared set', () {
      const createProduct = Endpoint<String>.post(
        '/products',
        name: 'CreateProduct',
        incoming: incomingGetProduct,
        authentication: .required,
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
        authentication: .required,
        responses: {204: ResponseSpec.empty()},
        issues: {SkuTaken.info},
      );
      expect(delete.issues, {SkuTaken.info});
    });
  });

  group('socket', () {
    const messages = SocketMessages<OutgoingProduct, OutgoingProduct>(
      incoming: OutgoingProduct.contract,
      outgoing: OutgoingProduct.contract,
    );
    const socket = Endpoint<String>.socket(
      '/products/:productId/watch',
      name: 'WatchProduct',
      incoming: incomingGetProduct,
      messages: messages,
      authentication: .required,
    );

    test('a socket endpoint opens with GET, and answers 101 with no body', () {
      expect(socket.method, HttpMethod.get);
      expect(socket.routeKey, 'GET /products/{productId}/watch');
      expect(socket.responses.keys, [101]);
      expect(socket.responses[101]!.contract, isNull);
    });

    test('a socket endpoint keeps the contracts of its messages', () {
      expect(socket.isSocket, isTrue);
      expect(socket.socket, same(messages));
      expect('${socket.socket}', 'SocketMessages(OutgoingProduct, OutgoingProduct)');
    });

    test('an endpoint of a method constructor is not a socket', () {
      expect(getProduct.isSocket, isFalse);
      expect(getProduct.socket, isNull);
    });

    test('a socket endpoint has no body, no idempotency key and no preconditions', () {
      expect((socket.maxBodyBytes, socket.consumes), (null, null));
      expect(socket.idempotency, Idempotency.none);
      expect(socket.preconditions, Preconditions.none);
    });
  });

  test('HttpMethod is in the contract package, so an endpoint can name its method', () {
    expect(HttpMethod.get.value, 'GET');
    expect(const HttpMethod('PURGE').value, 'PURGE');
  });
}
