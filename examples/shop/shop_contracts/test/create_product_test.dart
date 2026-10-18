/// Tests the contract and the endpoint of `CreateProduct` with no server.
///
/// The tests parse request parts directly, check the domain issues, and check the declaration of the endpoint.
library;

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
        images: [IncomingImage(url: 'https://cdn.example/desk.jpg', alt: 'The desk')],
      );
      final body = IncomingCreateProduct.contract.toRequest!(request).body;
      final parsed = parse(body).valueOrNull!;
      expect(
        (parsed.sku, parsed.name, parsed.description, parsed.supplierId, parsed.status),
        (request.sku, request.name, request.description, request.supplierId, request.status),
      );
      expect(parsed.price.toData(), request.price.toData());
      expect([for (final image in parsed.images) image.toData()], [request.images.single.toData()]);
    });

    test('the description and the status are optional, and the status is draft by default', () {
      final parsed = parse({
        'sku': 'DESK-01',
        'name': 'Standing desk',
        'price': {'amount': '349.00', 'currency': 'EUR'},
        'supplierId': '4f1c2a9e-8b3d-4c6e-9a7f-1d2e3f4a5b6c',
      }).valueOrNull!;
      expect((parsed.description, parsed.status), (null, IncomingProductStatus.draft));
      expect(parsed.images, isEmpty);
    });

    test('an image must be HTTPS, the URLs must be unique, and there are ten images or fewer', () {
      Map<String, Object?> body(List<Map<String, Object?>> images) => {
        'sku': 'DESK-01',
        'name': 'Standing desk',
        'price': {'amount': '349.00', 'currency': 'EUR'},
        'supplierId': '4f1c2a9e-8b3d-4c6e-9a7f-1d2e3f4a5b6c',
        'images': images,
      };
      Map<String, Object?> image(String url, {String alt = 'A desk'}) => {'url': url, 'alt': alt};
      List<(String, String?)> issues(Object? data) => [
        for (final issue in parse(data).issuesOrNull ?? const <Issue>[]) (issue.code, issue.pointer),
      ];

      expect(issues(body([image('http://cdn.example/a.jpg'), image('https://cdn.example/b.jpg', alt: '')])), [
        ('cadence.invalid_format', '/body/images/0/url'),
        ('cadence.too_small', '/body/images/1/alt'),
      ]);
      expect(issues(body([image('https://cdn.example/a.jpg'), image('https://cdn.example/a.jpg')])), [
        ('cadence.duplicate_item', '/body/images/1/url'),
      ]);
      expect(issues(body([for (var i = 0; i < 11; i++) image('https://cdn.example/$i.jpg')])), [
        ('cadence.too_large', '/body/images'),
      ]);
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

  test('the supplier and publish kinds have their codes, statuses and params', () {
    const kinds = <IssueKind>[UnknownSupplier('s1'), SupplierInactive('s1'), PublishRequiresImage()];
    expect(
      [for (final kind in kinds) '${kind.code} ${kind.status} ${kind.params}'],
      [
        'shop.unknown_supplier 400 {supplierId: s1}',
        'shop.supplier_inactive 409 {supplierId: s1}',
        'shop.publish_requires_image 400 {}',
      ],
    );
  });

  test('createProduct is POST /products for catalog staff, and 201 with Location and ETag', () {
    expect(
      (createProduct.method, createProduct.path, createProduct.name),
      (HttpMethod.post, '/products', 'CreateProduct'),
    );
    expect(createProduct.authentication, Authentication.required);
    expect(createProduct.access.scopes, {'products:write'});
    expect(createProduct.access.permissions, {'products.create', 'products.publish'});
    expect(createProduct.idempotency.scope.name, isNot('anonymous'));
    expect(createProduct.responses[201]!.headers, {'location', 'etag'});
    expect(createProduct.issues, {
      SkuTaken.info,
      UnknownSupplier.info,
      SupplierInactive.info,
      PublishRequiresImage.info,
      Forbidden.info,
    });
  });
}
