/// Tests the route of `DeleteProduct` with a store in memory: the delete, and the checks of `If-Match`.
library;

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:shop_service/shop_service.dart';
import 'package:test/test.dart';

import 'support/a_product.dart';
import 'support/mk_product_store.dart';
import 'support/shop_app.dart';

void main() {
  group('DeleteProduct with a store in memory', () {
    late MemoryProductStore store;
    late MkApp<ShopDeps> app;

    setUp(() {
      store = MemoryProductStore([
        aProduct(),
        aProduct(id: 'prd_draft', status: ProductStatus.draft),
        aProduct(id: 'prd_old', status: ProductStatus.discontinued),
      ]);
      app = shopApp(dependencies: ShopDeps.fake(products: store));
    });

    Future<MkResponse> delete(String id, {String? ifMatch}) {
      var request = MkRequest(HttpMethod.delete, '/products/$id');
      if (ifMatch != null) request = request.header('if-match', ifMatch);
      return app.send(request);
    }

    test('204 with no validators, and then GetProduct gives 404', () async {
      final res = await delete('prd_1', ifMatch: '"prd_1.3"');
      expect(res, hasStatus(204));
      expect(res.headers.contains('etag'), isFalse);
      expect(res.trace, visited([Node.missing, Node.hasIfMatch, Node.handleFound]));
      expect(await app.send(MkRequest.get('/products/prd_1')), hasStatus(404));
    });

    test('no If-Match gives 428, and the product stays', () async {
      final res = await delete('prd_1');
      expect(res, hasIssue(code: 'cadence.precondition_required', pointer: '/header/if-match'));
      expect(res.trace, haltedAt(Node.isPreconditionRequired));
      expect((await store.findById(const ProductId('prd_1'))).valueOrNull, isNotNull);
    });

    test('an old ETag gives 412, and the product stays', () async {
      expect(await delete('prd_1', ifMatch: '"prd_1.2"'), hasStatus(412));
      expect((await store.findById(const ProductId('prd_1'))).valueOrNull, isNotNull);
    });

    test('a second DELETE gives 404, because the product is not there now', () async {
      expect(await delete('prd_1', ifMatch: '"prd_1.3"'), hasStatus(204));
      expect(await delete('prd_1', ifMatch: '"prd_1.3"'), hasIssue(code: 'cadence.not_found'));
    });

    test('a draft can be deleted, and a discontinued product is 410', () async {
      expect(await delete('prd_draft', ifMatch: '*'), hasStatus(204));
      expect(await delete('prd_old', ifMatch: '"prd_old.3"'), hasStatus(410));
    });

    test('a bad id gives 400 before the If-Match check', () async {
      final res = await delete('lamp');
      expect(res, hasIssue(code: 'cadence.invalid_format', pointer: '/path/productId'));
    });
  });

  test('a delete that loses the race in the store gives 412', () async {
    final store = MkProductStore();
    store.mk
      ..next(MkReply.pass(aProduct()))
      ..next(MkReply.fail(const PreconditionFailed('If-Match')));
    final app = shopApp(dependencies: ShopDeps.fake(products: store));
    final res = await app.send(MkRequest(HttpMethod.delete, '/products/prd_1').header('if-match', '"prd_1.3"'));
    expect(res, hasStatus(412));
    expect(res.trace, haltedAt(Node.handleFound));
    expect(store.mk, allAnswersUsed);
  });
}
