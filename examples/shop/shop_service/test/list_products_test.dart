/// Tests the route of `ListProducts`: the paging contract, the filters and the refused operators.
library;

import 'package:cadence_test/cadence_test.dart';
import 'package:shop_contracts/shop_contracts.dart';
import 'package:shop_service/shop_service.dart';
import 'package:test/test.dart';

import 'support/a_product.dart';
import 'support/shop_app.dart';

void main() {
  final rows = <String, Map<String, Object?>>{};
  final store = MemoryProductStore.on(rows);
  final app = shopApp(dependencies: ShopDeps.fake(products: store));

  /// Replaces the products of the store with the [products].
  void seed(Iterable<Product> products) {
    rows.clear();
    products.forEach(store.put);
  }

  test('ListProducts keeps the paging contract, also with inserts between the pages', () async {
    await expectPagination(
      app,
      listProducts,
      seed: (count) => seed([for (var n = 0; n <= count; n++) aListedProduct(n)]),
      insert: () => [for (var n = 100; n < 106; n++) aListedProduct(n)].forEach(store.put),
    );
  });

  test('the filters select the currency and the start of the name', () async {
    seed([for (var n = 1; n <= 6; n++) aListedProduct(n, currency: n.isEven ? 'USD' : 'EUR')]);
    final usd = await app.send(MkRequest.get('/catalog').query('filter[currency]', 'USD').query('sort', 'name'));
    expect(usd, hasStatus(200));
    final items = ((usd.data! as Map<String, Object?>)['items']! as List<Object?>).cast<Map<String, Object?>>();
    expect([for (final item in items) item['id']], ['prd_4', 'prd_6', 'prd_2']);
    final chairs = await app.send(MkRequest.get('/catalog').query('filter[name][prefix]', 'Ch'));
    final found = ((chairs.data! as Map<String, Object?>)['items']! as List<Object?>).cast<Map<String, Object?>>();
    expect([for (final item in found) item['name']], everyElement('Chair'));
    expect(found, hasLength(2));
  });

  test('an operator that the filter does not allow is a 422 with the allowed operators', () async {
    final res = await app.send(MkRequest.get('/catalog').query('filter[currency][prefix]', 'E'));
    expect(res, allOf(hasStatus(422), hasIssue(code: 'cadence.not_one_of', pointer: '/query/filter/currency/prefix')));
  });
}
