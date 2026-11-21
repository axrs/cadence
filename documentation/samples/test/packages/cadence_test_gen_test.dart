import 'package:cadence_test/cadence_test.dart';
import 'package:test/test.dart';

import 'cadence_test_gen/mk_product_store.dart';
import 'cadence_test_gen/shop_service.dart';

// The test of the example of `cadence_test_gen`.
void main() {
  test('the generated mock answers from the queue of its type', () async {
    // #docregion example
    final store = MkProductStore();
    store.mkProductOrNull.next(MkReply.pass(const Product('prd_1', 'Lamp')));

    final app = MkApp(
      routes: shopRoutes,
      dependencies: ShopDeps(products: store),
    );
    expect(await app.send(MkRequest.get('/products/prd_1')), hasStatus(200));
    expect(store, allAnswersUsed);
    // #enddocregion example
  });
}
