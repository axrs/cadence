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

/// A body of `CreateProduct` with the [images].
Map<String, Object?> _withImages(List<Map<String, Object?>> images) => {
  'sku': 'DESK-01',
  'name': 'Standing desk',
  'price': {'amount': '349.00', 'currency': 'EUR'},
  'supplierId': '4f1c2a9e-8b3d-4c6e-9a7f-1d2e3f4a5b6c',
  'images': images,
};

/// An image at the [url], with the text [alt].
Map<String, Object?> _image(String url, {String alt = 'A desk'}) => {'url': url, 'alt': alt};

/// The code and the pointer of each issue of a body with the [images].
List<(String, String?)> _imageIssues(List<Map<String, Object?>> images) =>
    (parse(_withImages(images)).issuesOrNull ?? const <Issue>[]).map((issue) => (issue.code, issue.pointer)).toList();

void main() {
  group('IncomingCreateProduct', () {
    test('toRequest gives a body that parses to the same values', () {
      const request = IncomingCreateProduct(
        sku: 'DESK-01',
        name: 'Standing desk',
        description: 'Oak top',
        price: IncomingMoney(amount: '349.00', currency: 'EUR'),
        supplierId: '4f1c2a9e-8b3d-4c6e-9a7f-1d2e3f4a5b6c',
        status: .published,
        images: [IncomingImage(url: 'https://cdn.example/desk.jpg', alt: 'The desk')],
      );
      final body = IncomingCreateProduct.contract.toRequest!(request).body;
      final parsed = parse(body).valueOrNull!;
      expect(
        (parsed.sku, parsed.name, parsed.description, parsed.supplierId, parsed.status),
        (request.sku, request.name, request.description, request.supplierId, request.status),
      );
      expect(parsed.price.toData(), request.price.toData());
      expect(parsed.images.map((image) => image.toData()), [request.images.single.toData()]);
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

    test('an image must be HTTPS, with a text', () {
      expect(_imageIssues([_image('http://cdn.example/a.jpg'), _image('https://cdn.example/b.jpg', alt: '')]), [
        ('cadence.invalid_format', '/body/images/0/url'),
        ('cadence.too_small', '/body/images/1/alt'),
      ]);
    });

    test('the URLs of the images must be unique', () {
      expect(_imageIssues([_image('https://cdn.example/a.jpg'), _image('https://cdn.example/a.jpg')]), [
        ('cadence.duplicate_item', '/body/images/1/url'),
      ]);
    });

    test('there are ten images or fewer', () {
      final images = List.generate(11, (i) => _image('https://cdn.example/$i.jpg'));
      expect(_imageIssues(images), [('cadence.too_large', '/body/images')]);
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

  for (final (kind, text) in const <(IssueKind, String)>[
    (UnknownSupplier('s1'), 'shop.unknown_supplier 400 {supplierId: s1}'),
    (SupplierInactive('s1'), 'shop.supplier_inactive 409 {supplierId: s1}'),
    (PublishRequiresImage(), 'shop.publish_requires_image 400 {}'),
  ]) {
    test('${kind.code} has its status and params', () {
      expect('${kind.code} ${kind.status} ${kind.params}', text);
    });
  }

  test('createProduct is POST /products', () {
    expect(
      (createProduct.method, createProduct.path, createProduct.name),
      (HttpMethod.post, '/products', 'CreateProduct'),
    );
  });

  test('createProduct is for catalog staff, with a key of the caller', () {
    expect(createProduct.authentication, Authentication.required);
    expect(createProduct.access.scopes, {'products:write'});
    expect(createProduct.access.permissions, {'products.create', 'products.publish'});
    expect(createProduct.idempotency.scope.name, isNot('anonymous'));
  });

  test('createProduct gives 201 with Location and ETag, and its issues', () {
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
