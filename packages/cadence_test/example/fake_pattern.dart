/// The hand-written fake pattern of `cadence_test`, for one store with two methods.
///
/// Run it with `dart test example/fake_pattern.dart`.
library;

import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:test/test.dart';

// The code under test. In an app, these types are in the service package.

final class Product {
  const Product(this.id, this.name);
  final String id;
  final String name;
}

/// A store returns failures as values. It does not throw.
abstract interface class ProductStore {
  Future<Checked<Product?>> findById(String id);
  Future<Checked<void>> save(Product product);
}

/// Renames a product. A missing product gives `NotFound`.
Future<Checked<void>> rename(ProductStore store, String id, String name) async {
  switch (await store.findById(id)) {
    case Fail(:final issues):
      return Fail(issues);
    case Pass(value: null):
      return Fail(Issues.single(NotFound('product', id: id)));
    case Pass(value: final product?):
      return store.save(Product(product.id, name));
  }
}

// Step 1. Make one call class for each method of the interface. A sealed class lets a condition match one method.
// Give each call a `toString`, because `describe()` shows the calls with it.

// #docregion calls
sealed class ProductStoreCall {}

final class FindProduct extends ProductStoreCall {
  FindProduct(this.id);
  final String id;

  @override
  String toString() => 'FindProduct($id)';
}
// #enddocregion calls

final class SaveProduct extends ProductStoreCall {
  SaveProduct(this.product);
  final Product product;

  @override
  String toString() => 'SaveProduct(${product.id}, ${product.name})';
}

// Step 2. The recording mock: each method gives its call to `mk.reply`. If the methods have different answer types,
// use one queue for each answer type.

// #docregion mock
final class MkProductStore implements ProductStore {
  final finds = MkQueue<ProductStoreCall, Checked<Product?>>();
  final saves = MkQueue<ProductStoreCall, Checked<void>>();

  @override
  Future<Checked<Product?>> findById(String id) => finds.reply(FindProduct(id));

  @override
  Future<Checked<void>> save(Product product) => saves.reply(SaveProduct(product));
}
// #enddocregion mock

// Step 3. The simple fake: an in-memory store with no recording. Use it when a test does not examine the calls.

// #docregion fake
final class FakeProductStore implements ProductStore {
  FakeProductStore([Iterable<Product> seed = const []]) : products = {for (final p in seed) p.id: p};

  final Map<String, Product> products;

  @override
  Future<Checked<Product?>> findById(String id) async => Pass(products[id]);

  @override
  Future<Checked<void>> save(Product product) async {
    products[product.id] = product;
    return Checked.ok;
  }
}
// #enddocregion fake

// Step 4. In a test: add the answers with `next`, run the code, read the calls with `take`, and check that the test
// used each answer.

void main() {
  test('the recording mock gives the answers and records the calls', () async {
    // #docregion test
    final store = MkProductStore();
    store.finds.next(MkReply.pass(const Product('p1', 'Old')), condition: isA<FindProduct>());
    store.saves.next(MkReply.pass(null));

    expect(await rename(store, 'p1', 'New'), isA<Pass<void>>());

    final saved = store.saves.take().valueOrNull! as SaveProduct;
    expect(saved.product.name, 'New');
    expect(store.finds, allAnswersUsed);
    expect(store.saves, allAnswersUsed);
    // #enddocregion test
  });

  test('a failure of the store is an answer, not an exception', () async {
    final store = MkProductStore();
    store.finds.next(MkReply.fail(const Unavailable(), source: .store));

    final issue = (await rename(store, 'p1', 'New')).issuesOrNull!.single;
    expect(issue.code, 'cadence.unavailable');
    expect(store.saves.queries, 0);
  });

  test('the simple fake keeps the state in memory', () async {
    final store = FakeProductStore([const Product('p1', 'Old')]);
    await rename(store, 'p1', 'New');
    expect(store.products['p1']!.name, 'New');
    expect((await rename(store, 'p9', 'New')).issuesOrNull!.single.code, 'cadence.not_found');
  });
}
