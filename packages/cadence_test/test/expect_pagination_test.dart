import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:test/test.dart';

enum ProductSort { name, price }

final class Product {
  const Product(this.id, this.name, this.price);

  final String id;
  final String name;
  final int? price;

  static const contract = Contract<Product>(name: 'OutgoingProduct', schema: ObjectRule(_read), toData: _toData);

  static Checked<Product> _read(ObjectReader r) {
    final id = r.required('id', const TextRule());
    final name = r.required('name', const TextRule());
    final price = r.nullable('price', const Integer());
    return r.build(() => Product(id.value, name.value, price.value));
  }

  static Object? _toData(Product product) => {'id': product.id, 'name': product.name, 'price': product.price};
}

/// Makes [count] products. The names and the prices repeat, and some prices are `null`.
List<Product> products(int count, {int from = 0}) => [
  for (var i = from; i < from + count; i++)
    Product('p${'$i'.padLeft(3, '0')}', ['a', 'b', 'c'][i % 3], i % 4 == 0 ? null : i % 5),
];

const keyset = FakeKeyset<Product, ProductSort>(
  sorts: {ProductSort.name: _name, ProductSort.price: _price},
  tieBreaker: _id,
);

Object? _name(Product product) => product.name;
Object? _price(Product product) => product.price;
Object? _id(Product product) => product.id;

/// A keyset with no real tie-breaker: products with the same sort value have no order.
const broken = FakeKeyset<Product, ProductSort>(
  sorts: {ProductSort.name: _name, ProductSort.price: _price},
  tieBreaker: _none,
);

Object? _none(Product product) => null;

/// A keyset that ignores the sort: it gives the products in the order of their ids.
const ignoresSort = FakeKeyset<Product, ProductSort>(
  sorts: {ProductSort.name: _id, ProductSort.price: _id},
  tieBreaker: _id,
);

/// Reads the value of the [sort] from an item of the response.
Object? sortValue(Map<String, Object?> item, String sort) => item[sort];

Endpoint<PageRequest<ProductSort>> listProducts(Paging<ProductSort> paging) => Endpoint.get(
  '/products',
  name: 'ListProducts',
  incoming: RequestContract(
    name: 'IncomingListProducts',
    read: (r) {
      final page = r.page(paging);
      return r.build(() => page.value);
    },
  ),
  authentication: .none,
  responses: {200: ResponseSpec.page(Product.contract)},
);

const cursor = Paging<ProductSort>.cursor(
  sorts: ProductSort.values,
  defaultSort: 'name',
  tieBreaker: 'id',
  maxLimit: 50,
);
const offset = Paging<ProductSort>.offset(
  sorts: ProductSort.values,
  defaultSort: 'name',
  tieBreaker: 'id',
  maxLimit: 50,
  maxOffset: 1000,
);

/// Gives a page of the products in [store] with the [keyset].
final class ListHandler extends ActionHandler<PageRequest<ProductSort>> {
  const ListHandler(this.store, this.keyset);

  final List<Product> store;
  final FakeKeyset<Product, ProductSort> keyset;

  @override
  Future<Reply> handle(PageRequest<ProductSort> incoming, RequestContext ctx) async =>
      Reply.page(Product.contract, keyset.page(store, incoming));
}

void main() {
  final store = <Product>[];
  void seed(int count) => store
    ..clear()
    ..addAll(products(count));

  MkApp<String> app(
    Endpoint<PageRequest<ProductSort>> endpoint, {
    FakeKeyset<Product, ProductSort> with_ = keyset,
    String namespace = Problem.defaultNamespace,
  }) => MkApp<String>(
    routes: [Route.of(endpoint, (_) => ListHandler(store, with_))],
    deps: 'deps',
    namespace: namespace,
    work: const UnitOfWork.none(reason: 'in memory'),
  );

  test('passes for cursor paging, with items that the test adds between the pages', () async {
    final endpoint = listProducts(cursor);
    await expectPagination(app(endpoint), endpoint, seed: seed, insert: () => store.addAll(products(6, from: 100)));
  });

  test('passes for an app with its own namespace', () async {
    final endpoint = listProducts(cursor);
    await expectPagination(app(endpoint, namespace: 'shop'), endpoint, seed: seed);
  });

  test('passes for offset paging', () async {
    final endpoint = listProducts(offset);
    await expectPagination(app(endpoint), endpoint, seed: seed, count: 13, limit: 5);
  });

  test('fails for a store with no tie-breaker, and names the step', () async {
    final endpoint = listProducts(cursor);
    await expectLater(
      expectPagination(app(endpoint, with_: broken), endpoint, seed: seed),
      throwsA(isA<TestFailure>().having((failure) => failure.message, 'message', contains('step 2'))),
    );
  });

  test('with sortValue, passes for a store that sorts, and fails for a store that ignores the sort', () async {
    final endpoint = listProducts(cursor);
    await expectPagination(app(endpoint), endpoint, seed: seed, sortValue: sortValue);
    await expectLater(
      expectPagination(
        app(endpoint, with_: ignoresSort),
        endpoint,
        seed: seed,
        sortValue: sortValue,
      ),
      throwsA(isA<TestFailure>().having((failure) => failure.message, 'message', contains('not in order'))),
    );
  });

  test('fails for an endpoint with no paging', () async {
    const endpoint = Endpoint<String>.get(
      '/products',
      name: 'ListProducts',
      incoming: RequestContract(name: 'IncomingNothing', read: _nothing),
      authentication: .none,
      responses: {204: ResponseSpec.empty()},
    );
    await expectLater(
      expectPagination(app(listProducts(cursor)), endpoint, seed: seed),
      throwsA(isA<TestFailure>().having((failure) => failure.message, 'message', contains('has no paging'))),
    );
  });

  group('FakeKeyset', () {
    const request = PageRequest<ProductSort>(limit: 2, sort: [SortKey(ProductSort.price, descending: true)]);
    final items = products(8);

    test('sorts by the keys and the tie-breaker, with null first', () {
      final all = keyset.page(items, const PageRequest(limit: 8, sort: [SortKey(ProductSort.price)]));
      expect(all.items.map((product) => product.id), ['p000', 'p004', 'p005', 'p001', 'p006', 'p002', 'p007', 'p003']);
      expect((all.next, all.prev), (null, null));
    });

    PageRequest<ProductSort> after(PageDirection direction, List<Object?> keys) => PageRequest(
      limit: 2,
      sort: request.sort,
      cursor: Cursor(direction: direction, keys: keys, text: 'c'),
    );

    test('the first page gives its items and the keys of the next cursor', () {
      final first = keyset.page(items, request);
      expect(first.items.map((product) => product.id), ['p003', 'p007']);
      expect(first.next, [2, 'p007']);
    });

    test('a forward cursor starts after its keys', () {
      final second = keyset.page(items, after(.forward, keyset.page(items, request).next!));
      expect(second.items.map((product) => product.id), ['p002', 'p006']);
    });

    test('a backward cursor stops before its keys', () {
      final second = keyset.page(items, after(.forward, keyset.page(items, request).next!));
      final back = keyset.page(items, after(.backward, second.prev!));
      expect(back.items.map((product) => product.id), ['p003', 'p007']);
      expect(back.prev, isNull);
    });
  });
}

Checked<String> _nothing(RequestReader r) => r.build(() => '');
