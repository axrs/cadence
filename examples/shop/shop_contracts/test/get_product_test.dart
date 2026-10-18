/// Tests the contract of `GetProduct` and the outgoing contract of a product with no server.
///
/// The tests show that the contract collects each issue of a request, and that a value goes through its Data and
/// back with no change.
library;

import 'package:cadence_contract/cadence_contract.dart';
import 'package:shop_contracts/shop_contracts.dart';
import 'package:test/test.dart';

/// Parses a `GetProduct` request with the path parameter [id] and the query [query].
Checked<IncomingGetProduct> parse(String id, [Map<String, List<String>> query = const {}]) =>
    IncomingGetProduct.contract.parse(RequestParts(path: {'productId': id}, query: query));

/// The codes and the pointers of the issues of [result].
List<(String, String?)> issuesOf(Checked<Object?> result) => [
  for (final issue in result.issuesOrNull!) (issue.code, issue.pointer),
];

/// A published product with each optional field.
final lamp = OutgoingProduct(
  id: 'prd_1',
  sku: 'LAMP-01',
  name: 'Desk lamp',
  description: null,
  price: const OutgoingMoney(amount: '19.95', currency: 'EUR'),
  images: null,
  updatedAt: DateTime.utc(2026, 12, 6, 9, 30),
);

void main() {
  group('IncomingGetProduct', () {
    test('a request with no include has an empty set', () {
      expect(parse('prd_1').valueOrNull, const IncomingGetProduct(productId: 'prd_1'));
    });

    test('include is a list of names with a comma between them', () {
      expect(
        parse('prd_1', {
          'include': ['images,availability'],
        }).valueOrNull?.include,
        {ProductInclude.images, ProductInclude.availability},
      );
    });

    test('a bad id and an unknown include give all issues at once', () {
      final result = parse('lamp', {
        'include': ['images,price'],
      });
      expect(issuesOf(result), [
        ('cadence.invalid_format', '/path/productId'),
        ('cadence.not_one_of', '/query/include/1'),
      ]);
    });

    test('a name two times in include is an issue', () {
      expect(
        issuesOf(
          parse('prd_1', {
            'include': ['images,images'],
          }),
        ).single.$1,
        'cadence.duplicate_item',
      );
    });

    test('toRequest gives the parts that parse to the same request', () {
      const request = IncomingGetProduct(productId: 'prd_7', include: {ProductInclude.images});
      final parts = IncomingGetProduct.contract.toRequest!(request);
      expect(parts.path, {'productId': 'prd_7'});
      expect(parts.query, {'include': 'images'});
      expect(
        parse('prd_7', {
          'include': ['images'],
        }).valueOrNull,
        request,
      );
      expect(IncomingGetProduct.contract.toRequest!(const IncomingGetProduct(productId: 'prd_7')).query, isEmpty);
    });
  });

  group('OutgoingProduct', () {
    test('encodes to Data that parses again to the same values', () {
      final data = OutgoingProduct.contract.encode(lamp).valueOrNull! as Map<String, Object?>;
      expect(data['price'], {'amount': '19.95', 'currency': 'EUR'});
      expect(data.containsKey('images'), isTrue);
      expect(data['images'], isNull);
      final parsed = OutgoingProduct.contract.parse(data).valueOrNull!;
      expect((parsed.id, parsed.sku, parsed.name, parsed.updatedAt), (lamp.id, lamp.sku, lamp.name, lamp.updatedAt));
    });

    test('the images are in the Data when the product has them', () {
      final product = OutgoingProduct(
        id: lamp.id,
        sku: lamp.sku,
        name: lamp.name,
        description: 'A small lamp.',
        price: lamp.price,
        images: const [OutgoingImage(url: 'https://img.example.com/lamp.jpg', alt: null)],
        updatedAt: lamp.updatedAt,
      );
      final data = OutgoingProduct.contract.encode(product).valueOrNull! as Map<String, Object?>;
      expect(data['images'], [
        {'url': 'https://img.example.com/lamp.jpg', 'alt': null},
      ]);
    });

    test('a product that does not agree with its contract does not encode', () {
      final broken = OutgoingProduct(
        id: 'lamp',
        sku: lamp.sku,
        name: lamp.name,
        description: null,
        price: const OutgoingMoney(amount: '19.9', currency: 'euro'),
        images: const [OutgoingImage(url: 'http://img.example.com/lamp.jpg', alt: null)],
        updatedAt: lamp.updatedAt,
      );
      final result = OutgoingProduct.contract.encode(broken);
      final violation = result.issuesOrNull!.single;
      expect(violation.code, 'cadence.contract_violation');
      expect(
        [for (final cause in violation.causes!) cause.pointer],
        [
          '/body/id',
          '/body/price/amount',
          '/body/price/currency',
          '/body/images/0/url',
        ],
      );
    });
  });

  test('getProduct is GET /products/:productId with no authentication, and 200 or 304', () {
    expect(
      (getProduct.method, getProduct.path, getProduct.name),
      (HttpMethod.get, '/products/:productId', 'GetProduct'),
    );
    expect(getProduct.authentication, Authentication.none);
    expect(getProduct.responses.keys, [200, 304]);
    expect(getProduct.responses[200]!.contract, same(OutgoingProduct.contract));
  });
}
