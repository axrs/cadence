import 'dart:convert';
import 'dart:io';

import 'package:cadence/cadence.dart';
import 'package:test/test.dart';

/// The contract snapshot of version 1 of the example shop.
Map<String, Object?> shopSnapshot() =>
    jsonDecode(File('../../examples/shop/shop_service/test/contracts/v1.snapshot.json').readAsStringSync())
        as Map<String, Object?>;

/// Each value of the key `$ref` in [value].
Iterable<String> refsIn(Object? value) sync* {
  switch (value) {
    case final Map<String, Object?> map:
      for (final MapEntry(:key, :value) in map.entries) {
        if (key == r'$ref' && value is String) yield value;
        yield* refsIn(value);
      }
    case final List<Object?> list:
      for (final item in list) {
        yield* refsIn(item);
      }
  }
}

/// The content of a problem in each problem type.
const problemContent = {
  'application/problem+json': {
    'schema': {r'$ref': '#/components/schemas/Problem'},
  },
  'application/problem+cbor': {
    'schema': {r'$ref': '#/components/schemas/Problem'},
  },
};

/// The schema of the parameter `fields` of the catalog.
const fieldsSchema = {
  'type': 'array',
  'items': {
    'type': 'string',
    'enum': [
      'description',
      'id',
      'name',
      'price',
      'price.amount',
      'price.currency',
      'sku',
      '-description',
      '-id',
      '-name',
      '-price',
      '-price.amount',
      '-price.currency',
      '-sku',
    ],
  },
};

/// The header parameter of the version 2, which the policy requires.
final versionHeader = allOf(
  containsPair('name', 'Api-Version'),
  containsPair('in', 'header'),
  containsPair('required', true),
  containsPair('schema', {
    'type': 'string',
    'enum': ['2'],
  }),
);

/// For each operation of the [paths], the names of the parameters of its template and of its path parameters.
List<({String operation, List<String?> template, List<Object> declared})> pathParameters(Map<String, Object?> paths) =>
    [
      for (final MapEntry(key: path, value: operations) in paths.entries)
        for (final operation in (operations! as Map).values.cast<Map<Object?, Object?>>())
          (
            operation: '$path ${operation['operationId']}',
            template: RegExp(r'\{(\w+)\}').allMatches(path).map((m) => m[1]).toList(),
            declared: [
              for (final parameter in operation['parameters'] as List<Object?>? ?? const [])
                if (parameter case {'in': 'path', 'name': final Object name}) name,
            ],
          ),
    ];

void main() {
  final document = openApiDocument(
    shopSnapshot(),
    title: 'Shop',
    version: '1',
    mediaTypes: const ['application/json', 'application/cbor'],
    routes: const {
      'CreateProduct': {
        'endpoint': 'CreateProduct',
        'authentication': 'required',
        'scopes': ['products:write'],
      },
      'GetProduct': {'endpoint': 'GetProduct', 'authentication': 'none', 'scopes': <Object?>[]},
      'SearchProducts': {'endpoint': 'SearchProducts', 'authentication': 'optional', 'scopes': <Object?>[]},
    },
  );
  final paths = document['paths']! as Map<String, Object?>;
  final schemas = (document['components']! as Map)['schemas'] as Map<String, Object?>;

  Map<String, Object?> operation(String path, String method) =>
      (paths[path]! as Map<String, Object?>)[method]! as Map<String, Object?>;

  test('the document is OpenAPI 3.1 with the info and the dialect of JSON Schema 2020-12', () {
    expect(document['openapi'], '3.1.0');
    expect(document['info'], {'title': 'Shop', 'version': '1'});
    expect(document['jsonSchemaDialect'], jsonSchemaDialect);
    expect(document['servers'], [
      {'url': '/'},
    ]);
  });

  test('the summary of an operation is the name of its endpoint in words', () {
    expect(operation('/products/{productId}', 'get')['summary'], 'Get product');
    expect(operation('/products', 'post')['summary'], 'Create product');
  });

  test('the security of an operation comes from its route', () {
    expect((document['components']! as Map)['securitySchemes'], {
      'bearer': {'type': 'http', 'scheme': 'bearer'},
    });
    expect(operation('/products', 'post')['security'], [
      {
        'bearer': ['products:write'],
      },
    ]);
    expect(operation('/products/{productId}', 'get')['security'], isEmpty);
    expect(operation('/products', 'get')['security'], [
      <String, Object?>{},
      {'bearer': <String>[]},
    ]);
    // An endpoint with no route has no security.
    expect(operation('/products/{productId}', 'delete').containsKey('security'), isFalse);
  });

  test('each operation has the problems that the engine can give, and a default problem', () {
    final create = operation('/products', 'post')['responses']! as Map<String, Object?>;
    expect(create.keys, containsAll(['400', '401', '403', '415', 'default']));
    // A documented response keeps its issue codes.
    expect((create['400']! as Map)['x-cadence-issues'], ['shop.sku_taken', 'shop.supplier_inactive']);
  });

  test('a problem of the engine refers to Problem in each problem type', () {
    final create = operation('/products', 'post')['responses']! as Map<String, Object?>;
    expect((create['401']! as Map)['content'], problemContent);
  });

  test('an operation with no authentication and no body has no 401 and no 415', () {
    final get = operation('/products/{productId}', 'get')['responses']! as Map<String, Object?>;
    expect(get.keys, isNot(anyOf(contains('401'), contains('415'))));
    expect(get.keys, containsAll(['400', 'default']));
  });

  test('each endpoint is an operation on its path, with {name} for each path parameter', () {
    expect(paths.keys, containsAll(['/products/{productId}', '/products', '/shops/{shopId}/orders/{orderId}/refunds']));
    expect((paths['/products/{productId}']! as Map).keys, containsAll(['get', 'put', 'delete']));
    expect(operation('/products/{productId}', 'get')['operationId'], 'GetProduct');
    expect(document.toString(), isNot(contains('@events')));
  });

  test('a colon inside a segment is text, not a path parameter', () {
    final snapshot = shopSnapshot();
    final get = Map<String, Object?>.of(snapshot['GetProduct']! as Map<String, Object?>);
    final search = {...get, 'path': '/products/:productId/books:search'};
    final paths =
        openApiDocument(
              {'SearchBooks': search},
              title: 'Shop',
              version: '1',
              mediaTypes: const ['application/json'],
            )['paths']!
            as Map<String, Object?>;
    expect(paths.keys, ['/products/{productId}/books:search']);
  });

  test('the path and query parameters come from the request, and a csv list is not exploded', () {
    final parameters = operation('/products/{productId}', 'get')['parameters']! as List<Object?>;
    expect(parameters.first, {
      'name': 'productId',
      'in': 'path',
      'required': true,
      'schema': {
        'type': 'string',
        'maxLength': 36,
        'pattern': r'^prd_[A-Za-z0-9]{1,32}$',
        'description': 'The public id of the product. The service changes it into its own id type.',
        'examples': ['prd_1'],
        'x-cadence': {'patternName': 'product_id'},
      },
    });
    expect(
      parameters[1],
      allOf(containsPair('in', 'query'), containsPair('style', 'form'), containsPair('explode', false)),
    );
  });

  test('a body with a name is a component, and the request and the response use each media type', () {
    final get = operation('/products/{productId}', 'get');
    final ok = (get['responses']! as Map)['200'] as Map<String, Object?>;
    expect(ok['content'], {
      'application/json': {
        'schema': {r'$ref': '#/components/schemas/OutgoingProduct'},
      },
      'application/cbor': {
        'schema': {r'$ref': '#/components/schemas/OutgoingProduct'},
      },
    });
    expect(schemas['OutgoingProduct'], containsPair('type', 'object'));
    final create = operation('/products', 'post');
    expect(create['requestBody'], containsPair('required', true));
    expect(((create['requestBody']! as Map)['content'] as Map).keys, ['application/json', 'application/cbor']);
  });

  group('an endpoint that allows fields', () {
    Map<String, Object?>? fieldsOf(Map<String, Object?> operation) => (operation['parameters']! as List<Object?>)
        .cast<Map<String, Object?>>()
        .where((parameter) => parameter['name'] == 'fields')
        .singleOrNull;

    test('has the query parameter fields, as a list in one value', () {
      final fields = fieldsOf(operation('/catalog', 'get'));
      expect(fields, allOf(containsPair('in', 'query'), containsPair('style', 'form'), containsPair('explode', false)));
    });

    test('lists each path and each excluded path in the schema of fields', () {
      expect(fieldsOf(operation('/catalog', 'get'))?['schema'], fieldsSchema);
    });

    test('has a 400', () {
      expect((operation('/catalog', 'get')['responses']! as Map).keys, contains('400'));
    });

    test('is the only endpoint with the parameter fields', () {
      expect(fieldsOf(operation('/products/{productId}', 'get')), isNull);
    });
  });

  test('the body of a PATCH is in the media types of its endpoint, and each field of the patch is optional', () {
    final patch = operation('/products/{productId}', 'patch');
    final content = (patch['requestBody']! as Map)['content'] as Map<String, Object?>;
    expect(content.keys, ['application/json', 'application/merge-patch+json']);
    final schema = (content['application/json']! as Map)['schema'] as Map<String, Object?>;
    expect(schema['required'], isNull);
    expect((schema['properties']! as Map)['description'], containsPair('type', ['string', 'null']));
  });

  test('a problem response refers to Problem in each problem type, and lists its issue codes', () {
    final created = (operation('/products', 'post')['responses']! as Map)['400'] as Map<String, Object?>;
    expect(created['x-cadence-issues'], ['shop.sku_taken', 'shop.supplier_inactive']);
    expect(created['description'], 'Bad Request: shop.sku_taken, shop.supplier_inactive');
    expect((created['content']! as Map).keys, ['application/problem+json', 'application/problem+cbor']);
    expect(schemas.keys, containsAll(['Problem', 'Issue']));
  });

  test('each \$ref has its target in the components', () {
    final refs = refsIn(document).toSet();
    expect(refs, isNotEmpty);
    expect(refs, everyElement(startsWith('#/components/schemas/')));
    expect(refs.map((ref) => ref.substring('#/components/schemas/'.length)), everyElement(isIn(schemas.keys)));
  });

  test('each path parameter of a template is a parameter of its operations', () {
    final operations = pathParameters(paths);
    expect(operations, isNotEmpty);
    expect(
      {for (final op in operations) op.operation: op.declared.toSet()},
      {for (final op in operations) op.operation: op.template.toSet()},
    );
  });

  test('descriptionOf reads the Data of SchemaDescription.toData', () {
    final incoming = (shopSnapshot()['GetProduct']! as Map)['incoming'];
    expect(descriptionOf(incoming).toData(), incoming);
  });

  group('versioning', () {
    final policy = VersionPolicy(
      scheme: .major,
      versions: [
        VersionInfo(
          const .major(1),
          released: DateTime.utc(2026),
          deprecated: DateTime.utc(2026, 6),
          sunset: DateTime.utc(2027),
        ),
        VersionInfo(const .major(2), released: DateTime.utc(2026, 6)),
      ],
    );

    test('one version and no source give no versioning, and the document does not change', () {
      expect(openApiVersioning(const VersionPolicy.single(), const .major(1)), isEmpty);
    });

    group('a path source', () {
      final v2 = openApiVersioning(policy, const .major(2));
      final doc = openApiDocument(
        shopSnapshot(),
        title: 'Shop',
        version: '2',
        servers: const ['/', 'https://api.example.com/', 'https://example.com/api'],
        versioning: v2,
      );

      test('gives the prefix and the header of the version', () {
        expect(v2, {'pathPrefix': '/v2', 'header': 'api-version', 'required': false, 'value': '2'});
      });

      test('adds the prefix of the version to each server', () {
        expect(doc['servers'], [
          {'url': '/v2'},
          {'url': 'https://api.example.com/v2'},
          {'url': 'https://example.com/api/v2'},
        ]);
      });

      test('adds the header parameter, and a version that is not deprecated does not mark the operation', () {
        final get = ((doc['paths']! as Map)['/products/{productId}']! as Map)['get']! as Map<String, Object?>;
        expect(get['parameters'], contains(containsPair('name', 'api-version')));
        expect(get, isNot(contains('deprecated')));
      });
    });

    group('a header source that the policy requires', () {
      final headerOnly = VersionPolicy(
        scheme: .major,
        versions: policy.versions,
        sources: const [VersionSource.header('Api-Version')],
        whenMissing: const MissingVersion.required(),
      );
      final doc = openApiDocument(
        shopSnapshot(),
        title: 'Shop',
        version: '2',
        versioning: openApiVersioning(headerOnly, const .major(2)),
      );

      test('does not change the servers', () {
        expect(doc['servers'], [
          {'url': '/'},
        ]);
      });

      test('gives a required header parameter with the version', () {
        final get = ((doc['paths']! as Map)['/products/{productId}']! as Map)['get']! as Map<String, Object?>;
        expect((get['parameters']! as List<Object?>).last, versionHeader);
      });
    });

    test('a deprecated version marks each operation deprecated, with its sunset date', () {
      final doc = openApiDocument(
        shopSnapshot(),
        title: 'Shop',
        version: '1',
        versioning: openApiVersioning(policy, const .major(1)),
      );
      final operations = (doc['paths']! as Map<String, Object?>).values.expand(
        (item) => (item! as Map<String, Object?>).values,
      );
      expect(operations, isNotEmpty);
      expect(
        operations,
        everyElement(allOf(containsPair('deprecated', true), containsPair('x-sunset', '2027-01-01T00:00:00.000Z'))),
      );
    });
  });
}
