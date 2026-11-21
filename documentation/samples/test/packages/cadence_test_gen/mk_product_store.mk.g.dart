// GENERATED CODE. Do not change this file. Run build_runner to write it again.

part of 'mk_product_store.dart';

/// A call to a [ProductStore].
sealed class ProductStoreCall {}

/// A call of [ProductStore.findById].
final class FindByIdCall extends ProductStoreCall {
  /// Makes the call with the arguments of the method.
  FindByIdCall(this.id);

  /// The argument `id`.
  final String id;

  @override
  String toString() => 'FindByIdCall(id: $id)';
}

/// A call of [ProductStore.save].
final class SaveCall extends ProductStoreCall {
  /// Makes the call with the arguments of the method.
  SaveCall(this.product);

  /// The argument `product`.
  final Product product;

  @override
  String toString() => 'SaveCall(product: $product)';
}

/// A [ProductStore] that gives the answers of its queues, and records each call.
final class MkProductStore implements ProductStore {
  /// The answers and the calls of the methods that give `Checked<Product?>`: `findById`.
  final mkProductOrNull = MkQueue<ProductStoreCall, Checked<Product?>>(name: 'ProductStore.mkProductOrNull');

  /// The answers and the calls of the methods that give `Checked<void>`: `save`.
  final mkVoid = MkQueue<ProductStoreCall, Checked<void>>(name: 'ProductStore.mkVoid');

  /// The number of answers of all queues that no call used.
  int get unused => mkProductOrNull.unused + mkVoid.unused;

  /// The report of all queues: each answer and each call.
  String describe() => [mkProductOrNull.describe(), mkVoid.describe()].join('\n');

  @override
  Future<Checked<Product?>> findById(String id) => mkProductOrNull.reply(FindByIdCall(id));

  @override
  Future<Checked<void>> save(Product product) => mkVoid.reply(SaveCall(product));
}

/// A [ProductStore] that gives each call to the function [answer], and records nothing.
final class FakeProductStore implements ProductStore {
  /// Makes the fake. The [answer] function gives the answer of each call. The answer must have the
  /// type that the method gives in its `Future`.
  FakeProductStore.handler(this.answer);

  /// Gives the answer of each call.
  final Future<Object?> Function(ProductStoreCall call) answer;

  @override
  Future<Checked<Product?>> findById(String id) async => (await answer(FindByIdCall(id))) as Checked<Product?>;

  @override
  Future<Checked<void>> save(Product product) async => (await answer(SaveCall(product))) as Checked<void>;
}
