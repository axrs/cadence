import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:shop_contracts/shop_contracts.dart';
import 'package:shop_service/shop_service.dart';
import 'package:test/test.dart';

import 'support/a_product.dart';
import 'support/mk_product_store.dart';
import 'support/shop_app.dart';

// The tests for GetProduct. A later change adds the CBOR case.
void main() {
  group('GetProduct', () {
    late MkProductStore store;
    late MkApp<ShopDeps> app;

    setUp(() {
      store = MkProductStore();
      app = shopApp(
        routes: const [GetProductHandler.route],
        dependencies: ShopDeps.fake(products: store),
      );
    });

    tearDown(() => expect(store.mk, allAnswersUsed));

    test('200 with the public contract only', () async {
      store.mk.next(MkReply.pass(aProduct()));

      final res = await app.send(MkRequest.get('/products/${aProduct().id.value}').accept('application/json'));

      expect(res, allOf(hasStatus(200), hasContract(OutgoingProduct.contract)));
      expect(res.data, isNot(containsPair('costPrice', anything)));
      expect(res.data, isNot(containsPair('supplierId', anything)));
      expect(store.mk.queries, 1);
    });

    test('the store gets the id of the path', () async {
      store.mk.next(
        MkReply.compute((call) => Pass<Product?>(aProduct(id: (call! as FindProduct).id.value))),
      );
      final res = await app.send(MkRequest.get('/products/prd_42?include=images'));
      expect(res, hasData(allOf(containsPair('id', 'prd_42'), containsPair('images', isEmpty))));
    });

    test('every problem comes back in one 400', () async {
      final res = await app.send(MkRequest.get('/products/nope?include=images,bogus'));

      expect(res, hasStatus(400));
      expect(
        res.issues,
        hasOnlyIssues([
          hasIssue(code: 'cadence.invalid_format', pointer: '/path/productId'),
          hasIssue(code: 'cadence.not_one_of', pointer: '/query/include/1'),
        ]),
      );
      expect(res.trace, haltedAt(Node.fromContent));
      expect(store.mk.queries, 0);
    });

    test('a draft is a 404, and a discontinued product is a 410', () async {
      store.mk
        ..next(MkReply.pass(aProduct(status: ProductStatus.draft)))
        ..next(MkReply.pass(aProduct(status: ProductStatus.discontinued)));

      expect(await app.send(MkRequest.get('/products/${aProduct().id.value}')), hasStatus(404));
      expect(await app.send(MkRequest.get('/products/${aProduct().id.value}')), hasStatus(410));
    });

    test('a corrupt row is a 500 that hides its details', () async {
      // Strict mode refuses an internal issue, so this test turns it off.
      app = shopApp(
        routes: const [GetProductHandler.route],
        dependencies: ShopDeps.fake(products: store),
        strict: false,
      );
      store.mk.next(
        MkReply.fail(const ContractViolation('products row', direction: Direction.row), source: IssueSource.store),
      );

      final broken = await app.send(MkRequest.get('/products/${aProduct().id.value}'));
      expect(broken, hasStatus(500));
      expect(broken.issues, hasOnlyIssues([hasIssue(code: 'cadence.internal')]));
    });

    test('a 200 has the ETag of the version and the Last-Modified of the last change', () async {
      store.mk.next(MkReply.pass(aProduct(version: 3)));
      final res = await app.send(MkRequest.get('/products/${aProduct().id.value}'));
      expect(
        res,
        allOf(hasHeader('etag', ['"prd_1.3"']), hasHeader('last-modified', ['Sun, 06 Dec 2026 09:30:00 GMT'])),
      );
    });

    test('304 on a matching If-None-Match', () async {
      store.mk.next(MkReply.pass(aProduct(version: 3)));
      final res = await app.send(
        MkRequest.get('/products/${aProduct().id.value}').header('if-none-match', '"${aProduct().id.value}.3"'),
      );
      expect(res, allOf(hasStatus(304), hasHeader('etag', ['"prd_1.3"'])));
      expect(res.trace, visited([Node.missing, Node.hasIfNoneMatch]));
      expect(res.trace, haltedAt(Node.hasIfNoneMatch));
    });

    test('an old version in If-None-Match gives the 200', () async {
      store.mk.next(MkReply.pass(aProduct(version: 4)));
      final res = await app.send(
        MkRequest.get('/products/${aProduct().id.value}').header('if-none-match', '"prd_1.3"'),
      );
      expect(res, allOf(hasStatus(200), hasHeader('etag', ['"prd_1.4"'])));
    });
  });
}
