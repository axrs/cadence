import 'package:cadence_test/cadence_test.dart';
import 'package:test/test.dart';
import 'package:tutorial_step_04/contracts/products.dart';
import 'package:tutorial_step_04/service/app.dart';
import 'package:tutorial_step_04/service/product_store.dart';

// #docregion test
void main() {
  final app = MkApp(
    routes: serviceRoutes,
    dependencies: ShopDeps.fake(
      products: InMemoryProductStore(const [Product(id: 'prd_1', name: 'Desk lamp', priceCents: 4500)]),
    ),
  );

  test('GetProduct gives 200 with the product', () async {
    final res = await app.send(MkRequest.get('/products/prd_1'));
    expect(res, allOf(hasStatus(200), hasContract(OutgoingProduct.contract)));
    expect(res.data, {'id': 'prd_1', 'name': 'Desk lamp', 'priceCents': 4500});
  });

  test('GetProduct gives 404 if there is no product with the id', () async {
    expect(await app.send(MkRequest.get('/products/prd_9')), hasProblem(status: 404));
  });
}
// #enddocregion test
