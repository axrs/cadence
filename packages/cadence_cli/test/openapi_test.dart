import 'dart:convert';
import 'dart:io';

import 'package:cadence_cli/cadence_cli.dart';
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

void main() {
  final document = openApiDocument(
    shopSnapshot(),
    title: 'Shop',
    version: '1',
    mediaTypes: const ['application/json', 'application/cbor'],
  );
  final paths = document['paths']! as Map<String, Object?>;
  final schemas = (document['components']! as Map)['schemas'] as Map<String, Object?>;

  Map<String, Object?> operation(String path, String method) =>
      (paths[path]! as Map<String, Object?>)[method]! as Map<String, Object?>;

  test('the document is OpenAPI 3.1 with the info and the dialect of JSON Schema 2020-12', () {
    expect(document['openapi'], '3.1.0');
    expect(document['info'], {'title': 'Shop', 'version': '1'});
    expect(document['jsonSchemaDialect'], jsonSchemaDialect);
  });

  test('each endpoint is an operation on its path, with {name} for each path parameter', () {
    expect(paths.keys, containsAll(['/products/{productId}', '/products', '/shops/{shopId}/orders/{orderId}/refunds']));
    expect((paths['/products/{productId}']! as Map).keys, containsAll(['get', 'put', 'delete']));
    expect(operation('/products/{productId}', 'get')['operationId'], 'GetProduct');
    expect(document.toString(), isNot(contains('@events')));
  });

  test('the path and query parameters come from the request, and a csv list is not exploded', () {
    final parameters = operation('/products/{productId}', 'get')['parameters']! as List<Object?>;
    expect(parameters.first, {
      'name': 'productId',
      'in': 'path',
      'required': true,
      'schema': {
        'type': 'string',
        'pattern': r'^prd_[A-Za-z0-9]{1,32}$',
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
    for (final ref in refs) {
      expect(ref, startsWith('#/components/schemas/'));
      expect(schemas, contains(ref.substring('#/components/schemas/'.length)), reason: ref);
    }
  });

  test('each path parameter of a template is a parameter of its operations', () {
    for (final MapEntry(key: path, value: operations) in paths.entries) {
      final names = [for (final m in RegExp(r'\{(\w+)\}').allMatches(path)) m[1]];
      for (final operation in (operations! as Map).values) {
        final declared = [
          for (final parameter in (operation as Map)['parameters'] as List<Object?>? ?? const [])
            if (parameter case {'in': 'path', 'name': final Object name}) name,
        ];
        expect(declared, unorderedEquals(names), reason: '$path ${operation['operationId']}');
      }
    }
  });

  test('descriptionOf reads the Data of SchemaDescription.toData', () {
    final incoming = (shopSnapshot()['GetProduct']! as Map)['incoming'];
    expect(descriptionOf(incoming).toData(), incoming);
  });
}
