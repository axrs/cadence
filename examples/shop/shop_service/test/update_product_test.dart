/// Tests the route of `UpdateProduct` with a store in memory: the update, and the checks of `If-Match`.
library;

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:shop_contracts/shop_contracts.dart';
import 'package:shop_service/shop_service.dart';
import 'package:test/test.dart';

import 'support/a_product.dart';
import 'support/mk_product_store.dart';
import 'support/shop_app.dart';

/// A body that the contract accepts. Give [changes] to replace or add fields.
Map<String, Object?> aBody([Map<String, Object?> changes = const {}]) => {
  'name': 'Desk lamp, brass',
  'price': {'amount': '24.95', 'currency': 'EUR'},
  'status': 'published',
  ...changes,
};

void main() {
  group('UpdateProduct with a store in memory', () {
    late MemoryProductStore store;
    late MkApp<ShopDeps> app;

    setUp(() {
      store = MemoryProductStore([
        aProduct(),
        aProduct(id: 'prd_draft', status: ProductStatus.draft),
        aProduct(id: 'prd_old', status: ProductStatus.discontinued),
      ], () => DateTime.utc(2026, 12, 7, 10));
      app = shopApp(dependencies: ShopDeps.fake(products: store));
    });

    Future<MkResponse> update(String id, Map<String, Object?> body, {String? ifMatch = '"prd_1.3"'}) {
      var request = MkRequest(HttpMethod.put, '/products/$id', data: body);
      if (ifMatch != null) request = request.header('if-match', ifMatch);
      return app.send(request);
    }

    test('200 with the new fields, the next version, and the new validators', () async {
      final res = await update('prd_1', aBody());
      expect(res, allOf(hasStatus(200), hasContract(OutgoingProduct.contract)));
      expect(res, hasHeader('etag', ['"prd_1.4"']));
      expect(res, hasHeader('last-modified', ['Mon, 07 Dec 2026 10:00:00 GMT']));
      expect(res.data, containsPair('price', {'amount': '24.95', 'currency': 'EUR'}));
      final stored = (await store.findById(const ProductId('prd_1'))).valueOrNull!;
      expect((stored.name, stored.version, stored.sku.value), ('Desk lamp, brass', 4, 'LAMP-01'));
    });

    test('no If-Match gives 428, before the store is read', () async {
      final res = await update('prd_1', aBody(), ifMatch: null);
      expect(res, hasStatus(428));
      expect(res.trace, haltedAt(Node.isPreconditionRequired));
    });

    test('an old ETag gives 412, and the product does not change', () async {
      final res = await update('prd_1', aBody(), ifMatch: '"prd_1.2"');
      expect(res, hasIssue(code: 'cadence.precondition_failed', pointer: '/header/if-match'));
      expect(res.trace, haltedAt(Node.hasIfMatch));
      expect((await store.findById(const ProductId('prd_1'))).valueOrNull!.version, 3);
    });

    test('the second of two updates with the same ETag gives 412', () async {
      expect(await update('prd_1', aBody()), hasStatus(200));
      expect(await update('prd_1', aBody({'name': 'Lamp'})), hasStatus(412));
    });

    test('a draft can change, a missing product is 404, and a discontinued product is 410', () async {
      expect(await update('prd_draft', aBody(), ifMatch: '"prd_draft.3"'), hasStatus(200));
      expect(await update('prd_9', aBody(), ifMatch: '*'), hasStatus(404));
      expect(await update('prd_old', aBody(), ifMatch: '"prd_old.3"'), hasStatus(410));
    });

    test('discontinued is a valid state, so GetProduct gives 410 after it', () async {
      expect(await update('prd_1', aBody({'status': 'discontinued'})), hasStatus(200));
      expect(await app.send(MkRequest.get('/products/prd_1')), hasStatus(410));
    });

    test('every problem of the path and the body comes back in one 400', () async {
      final res = await update('lamp', {
        'price': {'amount': '24.9', 'currency': 'EUR'},
        'status': 'gone',
      });
      expect(
        res.issues,
        hasOnlyIssues([
          hasIssue(code: 'cadence.invalid_format', pointer: '/path/productId'),
          hasIssue(code: 'cadence.required', pointer: '/body/name'),
          hasIssue(code: 'cadence.invalid_format', pointer: '/body/price/amount'),
          hasIssue(code: 'cadence.not_one_of', pointer: '/body/status'),
        ]),
      );
    });
  });

  test('a write that loses the race in the store gives 412', () async {
    final store = MkProductStore();
    store.mk
      ..next(MkReply.pass(aProduct()))
      ..next(MkReply.fail(const PreconditionFailed('If-Match')));
    final app = shopApp(dependencies: ShopDeps.fake(products: store));
    final res = await app.send(
      MkRequest(HttpMethod.put, '/products/prd_1', data: aBody()).header('if-match', '"prd_1.3"'),
    );
    expect(res, hasStatus(412));
    expect(res.trace, haltedAt(Node.handleFound));
    expect(store.mk, allAnswersUsed);
  });
}
