import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:shop_contracts/shop_contracts.dart';
import 'package:shop_service/shop_service.dart';
import 'package:test/test.dart';

import 'support/a_product.dart';
import 'support/mk_product_store.dart';
import 'support/shop_app.dart';

const supplierId = '4f1c2a9e-8b3d-4c6e-9a7f-1d2e3f4a5b6c';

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
      final res = await create(aBody({'status': 'published'}));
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
      await create(aBody({'status': 'published'}));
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

    test('every problem of the body comes back in one 400', () async {
      final res = await create({
        'sku': 'desk',
        'price': {'amount': '349', 'currency': 'EUR'},
        'supplierId': supplierId,
        'status': 'discontinued',
      });
      expect(res, hasStatus(400));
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

  test('the handler gives the store the fields of the body, with the price in minor units', () async {
    final store = MkProductStore();
    late CreateProduct call;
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
}
