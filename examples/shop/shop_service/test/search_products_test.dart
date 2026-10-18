/// Tests the route of `SearchProducts` on the seed in memory: the text search, the price range, the sort and the
/// limit.
library;

import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:shop_contracts/shop_contracts.dart';
import 'package:shop_service/shop_service.dart';
import 'package:test/test.dart';

import 'support/mk_product_store.dart';
import 'support/shop_app.dart';

/// The supplier of each product of the seed.
const supplier = SupplierId('4f1c2a9e-8b3d-4c6e-9a7f-1d2e3f4a5b6c');

void main() {
  group('SearchProducts with the seed in memory', () {
    late MkApp<ShopDeps> app;

    setUp(() async {
      // The seed has a lamp (19.95 EUR) and a chair (129.00 EUR) that are published. It also has a draft and a
      // discontinued product. The search finds neither of them.
      // By name, the published products are: Desk lamp, Mug, Oak chair, Standing desk.
      final store = MemoryProductStore(seedProducts);
      for (final (sku, name, price) in [
        ('DESK-01', 'Standing desk', const Money.minor(34900, 'EUR')),
        ('MUG-01', 'Mug', const Money.minor(950, 'USD')),
      ]) {
        await store.create(
          NewProduct(
            sku: Sku(sku),
            name: name,
            description: null,
            price: price,
            supplierId: supplier,
            status: ProductStatus.published,
          ),
        );
      }
      app = shopApp(dependencies: ShopDeps.fake(products: store));
    });

    /// Gives the ids of the products that `GET /products?[query]` finds.
    Future<List<Object?>> ids(String query) async {
      final res = await app.send(MkRequest.get('/products${query.isEmpty ? '' : '?$query'}'));
      expect(res, allOf(hasStatus(200), hasContract(OutgoingProductList.contract)));
      return [for (final item in (res.data! as Map)['items'] as List) (item as Map)['id']];
    }

    test('no parameters give each published product, by name', () async {
      expect(await ids(''), ['prd_1', 'prd_4', 'prd_2', 'prd_3']);
    });

    test('q finds a text in the SKU, the name or the description, in any case', () async {
      expect(await ids('q=LAMP'), ['prd_1']);
      expect(await ids('q=desk'), ['prd_1', 'prd_3']);
      expect(await ids('q=sofa'), isEmpty);
    });

    test('a price range needs a currency, and then it filters', () async {
      expect(await ids('currency=EUR&minPrice=20.00&maxPrice=200.00'), ['prd_2']);
      expect(await ids('currency=USD'), ['prd_4']);
    });

    test('sort and limit', () async {
      expect(await ids('currency=EUR&sort=price'), ['prd_1', 'prd_2', 'prd_3']);
      expect(await ids('currency=EUR&sort=-price&limit=1'), ['prd_3']);
    });

    test('include=images adds the images to each product', () async {
      final res = await app.send(MkRequest.get('/products?q=lamp&include=images'));
      expect(res.data, {
        'items': [containsPair('images', isEmpty)],
      });
    });

    test('a price with no currency, and a minimum above the maximum, give one 422 with each rule', () async {
      final res = await app.send(MkRequest.get('/products?minPrice=50.00&maxPrice=10.00'));
      expect(res, hasStatus(422));
      expect(
        res.issues,
        hasOnlyIssues([
          hasIssue(
            code: 'cadence.inconsistent',
            pointer: '/query/minPrice',
            params: containsPair('rule', 'price_needs_currency'),
          ),
          hasIssue(
            code: 'cadence.inconsistent',
            pointer: '/query/maxPrice',
            params: containsPair('rule', 'price_needs_currency'),
          ),
          hasIssue(
            code: 'cadence.inconsistent',
            pointer: '/query/minPrice',
            params: containsPair('rule', 'min_not_above_max'),
          ),
        ]),
      );
    });

    test('the contract checks each parameter before the handler runs', () async {
      final res = await app.send(MkRequest.get('/products?limit=0&sort=cheap&colour=red'));
      expect(
        res.issues,
        hasOnlyIssues([
          hasIssue(code: 'cadence.not_one_of', pointer: '/query/sort'),
          hasIssue(code: 'cadence.too_small', pointer: '/query/limit'),
          hasIssue(code: 'cadence.unknown_field', pointer: '/query/colour'),
        ]),
      );
    });
  });

  test('the handler gives the store the parameters as a ProductSearch, with the prices as money', () async {
    final store = MkProductStore();
    late ProductSearch search;
    store.mk.next(
      MkReply.compute((call) {
        search = (call! as SearchProducts).search;
        return const Pass<Product?>(null);
      }),
    );
    final app = shopApp(dependencies: ShopDeps.fake(products: store));
    final res = await app.send(MkRequest.get('/products?q=lamp&currency=EUR&minPrice=10.00&sort=-price&limit=5'));
    expect(res, allOf(hasStatus(200), hasData({'items': isEmpty})));
    expect(
      (search.text, search.currency, search.minPrice, search.maxPrice),
      ('lamp', 'EUR', const Money.minor(1000, 'EUR'), null),
    );
    expect((search.sort, search.limit), (ProductSort.priceDown, 5));
  });
}
