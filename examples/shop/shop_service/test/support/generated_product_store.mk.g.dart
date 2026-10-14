// GENERATED CODE. Do not change this file. Run build_runner to write it again.

part of 'generated_product_store.dart';

/// A call to a [ProductStore].
sealed class ProductStoreCall {}

/// A call of [ProductStore.findById].
final class FindByIdCall extends ProductStoreCall {
  /// Makes the call with the arguments of the method.
  FindByIdCall(this.id);

  /// The argument `id`.
  final ProductId id;

  @override
  String toString() => 'FindByIdCall(id: $id)';
}

/// A call of [ProductStore.findIdBySku].
final class FindIdBySkuCall extends ProductStoreCall {
  /// Makes the call with the arguments of the method.
  FindIdBySkuCall(this.sku);

  /// The argument `sku`.
  final Sku sku;

  @override
  String toString() => 'FindIdBySkuCall(sku: $sku)';
}

/// A call of [ProductStore.create].
final class CreateCall extends ProductStoreCall {
  /// Makes the call with the arguments of the method.
  CreateCall(this.product);

  /// The argument `product`.
  final NewProduct product;

  @override
  String toString() => 'CreateCall(product: $product)';
}

/// A call of [ProductStore.update].
final class UpdateCall extends ProductStoreCall {
  /// Makes the call with the arguments of the method.
  UpdateCall(this.product);

  /// The argument `product`.
  final Product product;

  @override
  String toString() => 'UpdateCall(product: $product)';
}

/// A call of [ProductStore.delete].
final class DeleteCall extends ProductStoreCall {
  /// Makes the call with the arguments of the method.
  DeleteCall(this.product);

  /// The argument `product`.
  final Product product;

  @override
  String toString() => 'DeleteCall(product: $product)';
}

/// A call of [ProductStore.search].
final class SearchCall extends ProductStoreCall {
  /// Makes the call with the arguments of the method.
  SearchCall(this.search);

  /// The argument `search`.
  final ProductSearch search;

  @override
  String toString() => 'SearchCall(search: $search)';
}

/// A call of [ProductStore.list].
final class ListCall extends ProductStoreCall {
  /// Makes the call with the arguments of the method.
  ListCall(this.request, this.filter);

  /// The argument `request`.
  final PageRequest<ListSort> request;

  /// The argument `filter`.
  final ProductFilter filter;

  @override
  String toString() => 'ListCall(request: $request, filter: $filter)';
}

/// A call of [ProductStore.all].
final class AllCall extends ProductStoreCall {
  /// Makes the call with the arguments of the method.
  AllCall();

  @override
  String toString() => 'AllCall()';
}

/// A [ProductStore] that gives the answers of its queues, and records each call.
final class MkProductStore implements ProductStore {
  /// The answers and the calls of the methods that give `Checked<Product?>`: `findById`.
  final mkProductOrNull = MkQueue<ProductStoreCall, Checked<Product?>>(name: 'ProductStore.mkProductOrNull');

  /// The answers and the calls of the methods that give `Checked<ProductId?>`: `findIdBySku`.
  final mkProductIdOrNull = MkQueue<ProductStoreCall, Checked<ProductId?>>(name: 'ProductStore.mkProductIdOrNull');

  /// The answers and the calls of the methods that give `Checked<Product>`: `create`, `update`.
  final mkProduct = MkQueue<ProductStoreCall, Checked<Product>>(name: 'ProductStore.mkProduct');

  /// The answers and the calls of the methods that give `Checked<void>`: `delete`.
  final mkVoid = MkQueue<ProductStoreCall, Checked<void>>(name: 'ProductStore.mkVoid');

  /// The answers and the calls of the methods that give `Checked<List<Product>>`: `search`, `all`.
  final mkListOfProduct = MkQueue<ProductStoreCall, Checked<List<Product>>>(name: 'ProductStore.mkListOfProduct');

  /// The answers and the calls of the methods that give `Checked<Page<Product>>`: `list`.
  final mkPageOfProduct = MkQueue<ProductStoreCall, Checked<Page<Product>>>(name: 'ProductStore.mkPageOfProduct');

  /// The number of answers of all queues that no call used.
  int get unused =>
      mkProductOrNull.unused +
      mkProductIdOrNull.unused +
      mkProduct.unused +
      mkVoid.unused +
      mkListOfProduct.unused +
      mkPageOfProduct.unused;

  /// The report of all queues: each answer and each call.
  String describe() => [
    mkProductOrNull.describe(),
    mkProductIdOrNull.describe(),
    mkProduct.describe(),
    mkVoid.describe(),
    mkListOfProduct.describe(),
    mkPageOfProduct.describe(),
  ].join('\n');

  @override
  Future<Checked<Product?>> findById(ProductId id) => mkProductOrNull.reply(FindByIdCall(id));

  @override
  Future<Checked<ProductId?>> findIdBySku(Sku sku) => mkProductIdOrNull.reply(FindIdBySkuCall(sku));

  @override
  Future<Checked<Product>> create(NewProduct product) => mkProduct.reply(CreateCall(product));

  @override
  Future<Checked<Product>> update(Product product) => mkProduct.reply(UpdateCall(product));

  @override
  Future<Checked<void>> delete(Product product) => mkVoid.reply(DeleteCall(product));

  @override
  Future<Checked<List<Product>>> search(ProductSearch search) => mkListOfProduct.reply(SearchCall(search));

  @override
  Future<Checked<Page<Product>>> list(PageRequest<ListSort> request, ProductFilter filter) =>
      mkPageOfProduct.reply(ListCall(request, filter));

  @override
  Future<Checked<List<Product>>> all() => mkListOfProduct.reply(AllCall());
}

/// A [ProductStore] that gives each call to the function [answer], and records nothing.
final class FakeProductStore implements ProductStore {
  /// Makes the fake. The [answer] function gives the answer of each call. The answer must have the
  /// type that the method gives in its `Future`.
  FakeProductStore.handler(this.answer);

  /// Gives the answer of each call.
  final Future<Object?> Function(ProductStoreCall call) answer;

  @override
  Future<Checked<Product?>> findById(ProductId id) async => (await answer(FindByIdCall(id))) as Checked<Product?>;

  @override
  Future<Checked<ProductId?>> findIdBySku(Sku sku) async => (await answer(FindIdBySkuCall(sku))) as Checked<ProductId?>;

  @override
  Future<Checked<Product>> create(NewProduct product) async => (await answer(CreateCall(product))) as Checked<Product>;

  @override
  Future<Checked<Product>> update(Product product) async => (await answer(UpdateCall(product))) as Checked<Product>;

  @override
  Future<Checked<void>> delete(Product product) async => (await answer(DeleteCall(product))) as Checked<void>;

  @override
  Future<Checked<List<Product>>> search(ProductSearch search) async =>
      (await answer(SearchCall(search))) as Checked<List<Product>>;

  @override
  Future<Checked<Page<Product>>> list(PageRequest<ListSort> request, ProductFilter filter) async =>
      (await answer(ListCall(request, filter))) as Checked<Page<Product>>;

  @override
  Future<Checked<List<Product>>> all() async => (await answer(AllCall())) as Checked<List<Product>>;
}
