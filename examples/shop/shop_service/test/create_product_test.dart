/// Tests the route of `CreateProduct` with a store in memory, through `shopApp`.
///
/// The file also gives `aBody`, a valid request body that other tests use.
library;

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:cadence_xml/cadence_xml.dart';
import 'package:shop_contracts/shop_contracts.dart';
import 'package:shop_service/shop_service.dart';
import 'package:test/test.dart';

import 'support/a_product.dart';
import 'support/mk_product_store.dart';
import 'support/shop_app.dart';

/// The id of the active supplier of the local root.
const supplierId = '4f1c2a9e-8b3d-4c6e-9a7f-1d2e3f4a5b6c';

/// The fields of a published product with one image.
const published = {
  'status': 'published',
  'images': [
    {'url': 'https://cdn.example/desk.jpg', 'alt': 'The desk'},
  ],
};

/// A body that the contract accepts. Give [changes] to replace or add fields.
Map<String, Object?> aBody([Map<String, Object?> changes = const {}]) => {
  'sku': 'DESK-01',
  'name': 'Standing desk',
  'price': {'amount': '349.00', 'currency': 'EUR'},
  'supplierId': supplierId,
  ...changes,
};

void main() {
  test('ShopIssueMessages gives each domain kind its own message, and keeps the other messages', () {
    const messages = ShopIssueMessages();
    expect(messages.message(Issue(const SkuTaken('LAMP-01'))), 'An other product has the SKU LAMP-01');
    expect(messages.message(Issue(const NotFound('product'))), 'The product does not exist');
    expect(messages.message(Issue(const UnknownSupplier('s1'))), 'The supplier s1 does not exist');
    expect(messages.message(Issue(const SupplierInactive('s1'))), 'The supplier s1 is not active');
    expect(
      messages.message(Issue(const PublishRequiresImage())),
      'A published product must have one image or more',
    );
  });

  group('CreateProduct with a store in memory', () {
    late MemoryProductStore store;
    late MkApp<ShopDeps> app;

    setUp(() {
      store = MemoryProductStore([aProduct()], () => DateTime.utc(2026, 12, 7, 10));
      app = shopApp(dependencies: ShopDeps.fake(products: store));
    });

    Future<MkResponse> create(Map<String, Object?> body) => app.send(MkRequest.post('/products', data: body));

    test('201 with the product, its Location and its ETag', () async {
      final res = await create(aBody(published));
      expect(res, allOf(hasStatus(201), hasContract(OutgoingProduct.contract)));
      expect(res, allOf(hasHeader('location', ['/products/prd_2']), hasHeader('etag', ['"prd_2.1"'])));
      expect(
        res.data,
        allOf(
          containsPair('price', {'amount': '349.00', 'currency': 'EUR'}),
          containsPair('updatedAt', '2026-12-07T10:00:00.000Z'),
        ),
      );
      expect(res.data, isNot(containsPair('supplierId', anything)));
      expect(res.trace, haltedAt(Node.toContent));
    });

    test('GetProduct can read a published product, with the same ETag', () async {
      await create(aBody(published));
      final res = await app.send(MkRequest.get('/products/prd_2'));
      expect(res, allOf(hasStatus(200), hasHeader('etag', ['"prd_2.1"'])));
    });

    test('a new product is a draft by default, so GetProduct gives 404', () async {
      expect(await create(aBody()), hasStatus(201));
      expect(await app.send(MkRequest.get('/products/prd_2')), hasStatus(404));
    });

    test('a SKU that is not free gives 409 at /body/sku, and the store keeps no new product', () async {
      final res = await create(aBody({'sku': 'LAMP-01'}));
      expect(res, hasStatus(409));
      expect(res.issues, hasOnlyIssues([hasIssue(code: 'shop.sku_taken', pointer: '/body/sku')]));
      expect((await store.findById(const ProductId('prd_2'))).valueOrNull, isNull);
    });

    test('every problem of the body comes back in one 422', () async {
      final res = await create({
        'sku': 'desk',
        'price': {'amount': '349', 'currency': 'EUR'},
        'supplierId': supplierId,
        'status': 'discontinued',
      });
      expect(res, hasStatus(422));
      expect(
        res.issues,
        hasOnlyIssues([
          hasIssue(code: 'cadence.invalid_format', pointer: '/body/sku'),
          hasIssue(code: 'cadence.required', pointer: '/body/name'),
          hasIssue(code: 'cadence.invalid_format', pointer: '/body/price/amount'),
          hasIssue(code: 'cadence.not_one_of', pointer: '/body/status'),
        ]),
      );
    });

    test('the 201 has the images of the product', () async {
      final res = await create(aBody(published));
      expect(
        res.data,
        containsPair('images', [
          {'url': 'https://cdn.example/desk.jpg', 'alt': 'The desk'},
        ]),
      );
    });

    test('an unknown supplier is 400, an inactive supplier is 409, and a 400 comes first', () async {
      expect(
        await create(aBody({'supplierId': '0d6c2b1a-3e4f-4a5b-8c7d-9e0f1a2b3c4d'})),
        allOf(hasStatus(400), hasIssue(code: 'shop.unknown_supplier', pointer: '/body/supplierId')),
      );
      expect(
        await create(aBody({'supplierId': '9b8e7d6c-5a4f-4e3d-8c2b-1a0f9e8d7c6b'})),
        allOf(hasStatus(409), hasIssue(code: 'shop.supplier_inactive', pointer: '/body/supplierId')),
      );
      final both = await create(aBody({'sku': 'LAMP-01', 'status': 'published'}));
      expect(both, hasStatus(400));
      expect(
        both.issues,
        hasOnlyIssues([
          hasIssue(code: 'shop.sku_taken', pointer: '/body/sku'),
          hasIssue(code: 'shop.publish_requires_image', pointer: '/body/images'),
        ]),
      );
    });

    test('keeps the idempotency contract with an optional key', () async {
      await expectIdempotent(
        app,
        createProduct,
        request: MkRequest.post('/products', data: aBody()),
        mutated: MkRequest.post('/products', data: aBody({'name': 'Sitting desk'})),
        failing: MkRequest.post('/products', data: aBody({'sku': 'LAMP-01'})),
      );
    });

    test('with a key, a retry replays the 201; with no key, a retry is 409 SkuTaken', () async {
      const key = '4f9c2a3e-6b1d-4f0e-9d0a-2f5a7c1e8b11';
      final first = await app.send(MkRequest.post('/products', data: aBody()).idempotencyKey(key));
      final retry = await app.send(MkRequest.post('/products', data: aBody()).idempotencyKey(key));
      expect(retry, allOf(hasStatus(201), hasHeader('idempotent-replayed', ['true'])));
      expect(retry, hasHeader('location', first.headers.values('location')));
      expect((await store.findById(const ProductId('prd_3'))).valueOrNull, isNull, reason: 'the handler ran once');
      final noKey = await create(aBody());
      expect(noKey, hasStatus(409));
      expect(noKey.issues, hasOnlyIssues([hasIssue(code: 'shop.sku_taken', pointer: '/body/sku')]));
    });
  });

  group('CreateProduct and the role of the caller', () {
    Future<MkResponse> createAs(StaffUser? user, Map<String, Object?> body) => shopApp(
      authenticator: user == null ? MkAuthenticator<ShopDeps>.anonymous() : staffAuthenticator(user),
    ).send(MkRequest.post('/products', data: body));

    const editor = StaffUser('usr_editor', catalogRole: CatalogRole.editor);

    test('an anonymous caller gets 401', () async {
      expect(await createAs(null, aBody()), hasStatus(401));
    });

    test('a viewer cannot make a product', () async {
      final res = await createAs(const StaffUser('usr_viewer', catalogRole: CatalogRole.viewer), aBody());
      expect(
        res,
        allOf(hasStatus(403), hasIssue(code: 'cadence.forbidden', params: {'permission': 'products.create'})),
      );
    });

    test('an editor can make a draft, and gets 403 at /body/status for a published product', () async {
      expect(await createAs(editor, aBody()), hasStatus(201));
      final res = await createAs(editor, aBody(published));
      expect(res, hasStatus(403));
      expect(res.issues, hasOnlyIssues([hasIssue(code: 'cadence.forbidden', pointer: '/body/status')]));
    });

    test('a caller with no scope products:write gets 403', () async {
      final res = await shopApp(
        authenticator: MkAuthenticator<ShopDeps>.as(publisher),
      ).send(MkRequest.post('/products', data: aBody()));
      expect(res, allOf(hasStatus(403), hasIssue(code: 'cadence.insufficient_scope')));
    });
  });

  test('the handler gives the store the fields of the body, with the price in minor units', () async {
    final store = MkProductStore();
    late CreateProduct call;
    // The SKU is free.
    store.mk.next(const MkReply.value(Pass<Product?>(null)));
    store.mk.next(
      MkReply.compute((received) {
        call = received! as CreateProduct;
        return Pass<Product?>(aProduct(id: 'prd_7'));
      }),
    );
    final app = shopApp(dependencies: ShopDeps.fake(products: store));
    final res = await app.send(MkRequest.post('/products', data: aBody({'description': 'Oak top'})));
    expect(res, hasHeader('location', ['/products/prd_7']));
    expect(store.mk, allAnswersUsed);
    expect(
      (call.product.sku.value, call.product.name, call.product.description, call.product.status),
      ('DESK-01', 'Standing desk', 'Oak top', ProductStatus.draft),
    );
    expect(call.product.price, const Money.minor(34900, 'EUR'));
    expect(call.product.supplierId.value, supplierId);
  });

  group('CreateProduct in XML', () {
    late MkApp<ShopDeps> app;

    setUp(() {
      final store = MemoryProductStore([aProduct()], () => DateTime.utc(2026, 12, 7, 10));
      app = shopApp(
        dependencies: ShopDeps.fake(products: store),
        codecs: CodecRegistry(const [JsonCodec(), XmlCodec()], fallback: const JsonCodec()),
      );
    });

    Future<MkResponse> create(Map<String, Object?> body) => app.send(
      MkRequest.post('/products', data: body).contentType('application/xml').accept('application/xml'),
    );

    test('an XML body gives 201, and the engine reads its texts with Coercion.fromText', () async {
      final res = await create(aBody(published));
      expect(res, allOf(hasStatus(201), hasHeader('location', ['/products/prd_2'])));
      expect(res.contentType?.toString(), 'application/xml');
      expect(res, hasData(allOf(containsPair('sku', 'DESK-01'), containsPair('images', hasLength(1)))));
    });

    test('every problem of an XML body comes back in one application/problem+xml', () async {
      final res = await create({
        'sku': 'desk',
        'price': {'amount': '349', 'currency': 'EUR'},
        'supplierId': supplierId,
        'status': 'discontinued',
      });
      expect(res, hasStatus(422));
      expect(res.contentType?.toString(), 'application/problem+xml');
      final codes = [
        for (final issue in (res.data! as Map)['issues'] as List) ((issue as Map)['code'], issue['pointer']),
      ];
      expect(codes, [
        ('cadence.invalid_format', '/body/sku'),
        ('cadence.required', '/body/name'),
        ('cadence.invalid_format', '/body/price/amount'),
        ('cadence.not_one_of', '/body/status'),
      ]);
    });
  });
}
