/// Tests the route of `ListProducts`: the paging contract, the filters and the refused operators.
library;

import 'package:cadence_test/cadence_test.dart';
import 'package:shop_contracts/shop_contracts.dart';
import 'package:shop_service/shop_service.dart';
import 'package:test/test.dart';

import 'support/a_product.dart';
import 'support/shop_app.dart';

/// The items of the page in the response [res].
List<Map<String, Object?>> _itemsOf(MkResponse res) =>
    ((res.data! as Map<String, Object?>)['items']! as List<Object?>).cast<Map<String, Object?>>();

void main() {
  final rows = <String, Map<String, Object?>>{};
  final store = InMemoryProductStore.on(rows);
  final app = shopApp(deps: ShopDeps.fake(products: store));

  /// Replaces the products of the store with the [products].
  void seed(Iterable<Product> products) {
    rows.clear();
    products.forEach(store.put);
  }

  test('ListProducts keeps the paging contract, also with inserts between the pages', () async {
    await expectPagination(
      app,
      listProducts,
      seed: (count) => seed(List.generate(count + 1, aListedProduct)),
      insert: () => List.generate(6, (n) => aListedProduct(100 + n)).forEach(store.put),
    );
  });

  group('with six products in two currencies', () {
    setUp(() => seed(List.generate(6, (i) => aListedProduct(i + 1, currency: (i + 1).isEven ? 'USD' : 'EUR'))));

    test('the filter of the currency selects the products in that currency', () async {
      final usd = await app.send(MkRequest.get('/catalog').query('filter[currency]', 'USD').query('sort', 'name'));
      expect(usd, hasStatus(200));
      expect(_itemsOf(usd).map((item) => item['id']), ['prd_4', 'prd_6', 'prd_2']);
    });

    test('the filter of the name selects the products whose name starts with the prefix', () async {
      final chairs = await app.send(MkRequest.get('/catalog').query('filter[name][prefix]', 'Ch'));
      expect(_itemsOf(chairs).map((item) => item['name']), ['Chair', 'Chair']);
    });
  });

  test('an operator that the filter does not allow is a 422 with the allowed operators', () async {
    final res = await app.send(MkRequest.get('/catalog').query('filter[currency][prefix]', 'E'));
    expect(res, allOf(hasStatus(422), hasIssue(code: 'cadence.not_one_of', pointer: '/query/filter/currency/prefix')));
  });

  group('?fields=name', () {
    late MkResponse res;
    setUp(() async {
      seed(List.generate(30, (i) => aListedProduct(i + 1)));
      res = await app.send(MkRequest.get('/catalog').query('fields', 'name'));
    });

    test('keeps only the name of each product', () {
      expect(res, hasStatus(200));
      expect(_itemsOf(res), isNotEmpty);
      expect(_itemsOf(res).map((item) => item.keys.toList()), everyElement(['name']));
    });

    test('keeps the cursors of the page', () {
      expect(((res.data! as Map<String, Object?>)['page']! as Map<String, Object?>)['next'], isA<String>());
    });
  });

  test('a field that ListProducts does not allow is a 400 at /query/fields', () async {
    final res = await app.send(MkRequest.get('/catalog').query('fields', 'name,costPrice'));
    expect(res, allOf(hasStatus(400), hasIssue(code: 'cadence.field_not_selectable', pointer: '/query/fields')));
  });
}
