import 'package:cadence_test/cadence_test.dart';
import 'package:test/test.dart';
import 'package:tutorial_step_06/service/app.dart';
import 'package:tutorial_step_06/service/product_store.dart';
import 'package:tutorial_step_06/service/staff.dart';

// #docregion test
void main() {
  final app = MkApp(
    routes: serviceRoutes,
    authenticator: const StaffAuthenticator(),
    dependencies: ShopDeps.fake(
      products: InMemoryProductStore(const [
        Product(id: 'prd_1', name: 'Desk lamp', priceCents: 4500),
        Product(id: 'prd_2', name: 'Floor lamp', priceCents: 12900),
        Product(id: 'prd_3', name: 'Desk chair', priceCents: 15900),
      ]),
    ),
  );

  test('SearchProducts gives the products with the text and in the prices, by name', () async {
    final res = await app.send(MkRequest.get('/products').query('q', 'lamp').query('maxPriceCents', 20000));
    expect(res, hasStatus(200));
    expect(res.data, {
      'items': [
        {'id': 'prd_1', 'name': 'Desk lamp', 'priceCents': 4500},
        {'id': 'prd_2', 'name': 'Floor lamp', 'priceCents': 12900},
      ],
    });
  });

  test('SearchProducts gives 422 with each bad parameter at one time', () async {
    final res = await app.send(MkRequest.get('/products').query('q', 'x').query('limit', 500).query('color', 'red'));
    expect(res, hasProblem(status: 422));
    expect(
      res,
      hasOnlyIssues([
        hasIssue(code: 'cadence.too_small', pointer: '/query/q'),
        hasIssue(code: 'cadence.too_large', pointer: '/query/limit'),
        hasIssue(code: 'cadence.unknown_field', pointer: '/query/color'),
      ]),
    );
  });

  test('SearchProducts gives 422 if the lowest price is more than the highest price', () async {
    final res = await app.send(MkRequest.get('/products').query('minPriceCents', 5000).query('maxPriceCents', 100));
    expect(
      res,
      allOf(hasProblem(status: 422), hasIssue(code: 'cadence.inconsistent', pointer: '/query/minPriceCents')),
    );
  });
}
// #enddocregion test
