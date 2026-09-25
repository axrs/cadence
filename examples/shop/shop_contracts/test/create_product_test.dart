import 'package:cadence_contract/cadence_contract.dart';
import 'package:shop_contracts/shop_contracts.dart';
import 'package:test/test.dart';

/// Parses a `CreateProduct` request with the [body].
Checked<IncomingCreateProduct> parse(Object? body) =>
    IncomingCreateProduct.contract.parse(RequestParts(body: DecodedBody(body)));

void main() {
  group('IncomingCreateProduct', () {
    test('toRequest gives a body that parses to the same values', () {
      const request = IncomingCreateProduct(
        sku: 'DESK-01',
        name: 'Standing desk',
        description: 'Oak top',
        price: IncomingMoney(amount: '349.00', currency: 'EUR'),
        supplierId: '4f1c2a9e-8b3d-4c6e-9a7f-1d2e3f4a5b6c',
        status: IncomingProductStatus.published,
      );
      final body = IncomingCreateProduct.contract.toRequest!(request).body;
      final parsed = parse(body).valueOrNull!;
      expect(
        (parsed.sku, parsed.name, parsed.description, parsed.supplierId, parsed.status),
        (request.sku, request.name, request.description, request.supplierId, request.status),
      );
      expect(parsed.price.toData(), request.price.toData());
    });

    test('the description and the status are optional, and the status is draft by default', () {
      final parsed = parse({
        'sku': 'DESK-01',
        'name': 'Standing desk',
        'price': {'amount': '349.00', 'currency': 'EUR'},
        'supplierId': '4f1c2a9e-8b3d-4c6e-9a7f-1d2e3f4a5b6c',
      }).valueOrNull!;
      expect((parsed.description, parsed.status), (null, IncomingProductStatus.draft));
    });

    test('a request with no body is not valid', () {
      expect(parse(null).issuesOrNull, isNotNull);
    });
  });

  test('SkuTaken is a public 409 with the SKU in its params', () {
    const kind = SkuTaken('LAMP-01');
    expect((kind.code, kind.status), ('shop.sku_taken', 409));
    expect(kind.params, {'sku': 'LAMP-01'});
  });

  test('createProduct is POST /products with no authentication, and 201 with Location and ETag', () {
    expect(
      (createProduct.method, createProduct.path, createProduct.name),
      (HttpMethod.post, '/products', 'CreateProduct'),
    );
    expect(createProduct.authentication, Authentication.none);
    expect(createProduct.responses[201]!.headers, {'location', 'etag'});
    expect(createProduct.issues, {SkuTaken.info});
  });
}
