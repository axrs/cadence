/// A recording mock of the product store, in the hand-written fake pattern.
library;

import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:shop_contracts/shop_contracts.dart';
import 'package:shop_service/shop_service.dart';

/// A call to a [ProductStore].
sealed class ProductStoreCall {}

/// A call of `findById`.
final class FindProduct extends ProductStoreCall {
  /// Makes the call for the product [id].
  FindProduct(this.id);

  /// The id of the product.
  final ProductId id;

  @override
  String toString() => 'FindProduct(${id.value})';
}

/// A call of `findIdBySku`.
final class FindSku extends ProductStoreCall {
  /// Makes the call for the [sku].
  FindSku(this.sku);

  /// The SKU.
  final Sku sku;

  @override
  String toString() => 'FindSku(${sku.value})';
}

/// A call of `create`.
final class CreateProduct extends ProductStoreCall {
  /// Makes the call for the [product].
  CreateProduct(this.product);

  /// The fields of the new product.
  final NewProduct product;

  @override
  String toString() => 'CreateProduct(${product.sku.value})';
}

/// A call of `update`.
final class UpdateProduct extends ProductStoreCall {
  /// Makes the call for the [product].
  UpdateProduct(this.product);

  /// The product with its new fields and its old version.
  final Product product;

  @override
  String toString() => 'UpdateProduct(${product.id.value}, version ${product.version})';
}

/// A call of `delete`.
final class DeleteProduct extends ProductStoreCall {
  /// Makes the call for the [product].
  DeleteProduct(this.product);

  /// The product, with the version that the request saw.
  final Product product;

  @override
  String toString() => 'DeleteProduct(${product.id.value}, version ${product.version})';
}

/// A call of `search`.
final class SearchProducts extends ProductStoreCall {
  /// Makes the call for the [search].
  SearchProducts(this.search);

  /// The search.
  final ProductSearch search;

  @override
  String toString() => 'SearchProducts(${search.text})';
}

/// A call of `list`.
final class ListProducts extends ProductStoreCall {
  /// Makes the call for the [request] and the [filter].
  ListProducts(this.request, this.filter);

  /// The page that the request asks for.
  final PageRequest<ListSort> request;

  /// The filters.
  final ProductFilter filter;

  @override
  String toString() => 'ListProducts(${request.limit})';
}

/// A call of `all`.
final class AllProducts extends ProductStoreCall {
  @override
  String toString() => 'AllProducts()';
}

/// A [ProductStore] that gives the answers of its queue [mk], and records each call.
final class MkProductStore implements ProductStore {
  /// The answers and the calls.
  final mk = MkQueue<ProductStoreCall, Checked<Product?>>(name: 'products');

  @override
  Future<Checked<Product?>> findById(ProductId id) => mk.reply(FindProduct(id));

  /// Gives the next answer of [mk]. A `Pass` with a product gives the id of that product. A `Pass` with `null`
  /// tells that the SKU is free.
  @override
  Future<Checked<ProductId?>> findIdBySku(Sku sku) async => switch (await mk.reply(FindSku(sku))) {
    Pass(value: final Product product) => Pass(product.id),
    Pass() => const Pass(null),
    Fail(:final issues) => Fail(issues),
  };

  /// Gives the next answer of [mk]. The answer must be a `Pass` with a product, or a `Fail`.
  @override
  Future<Checked<Product>> create(NewProduct product) async => switch (await mk.reply(CreateProduct(product))) {
    Pass(value: final Product created) => Pass(created),
    Pass() => Fail(Issues.single(const Unexpected('MkProductStore.create needs a product'))),
    Fail(:final issues) => Fail(issues),
  };

  /// Gives the next answer of [mk]. The answer must be a `Pass` with a product, or a `Fail`.
  @override
  Future<Checked<Product>> update(Product product) async => switch (await mk.reply(UpdateProduct(product))) {
    Pass(value: final Product updated) => Pass(updated),
    Pass() => Fail(Issues.single(const Unexpected('MkProductStore.update needs a product'))),
    Fail(:final issues) => Fail(issues),
  };

  /// Gives the next answer of [mk]. A `Pass` with a product gives a list with that product. A `Pass` with `null`
  /// gives an empty list.
  /// Gives the next answer of [mk]. A `Pass` with a product gives a page with that product. A `Pass` with `null`
  /// gives an empty page.
  @override
  Future<Checked<Page<Product>>> list(PageRequest<ListSort> request, ProductFilter filter) async =>
      switch (await mk.reply(ListProducts(request, filter))) {
        Pass(value: final Product product) => Pass(Page(items: [product], request: request)),
        Pass() => Pass(Page(items: const [], request: request)),
        Fail(:final issues) => Fail(issues),
      };

  @override
  Future<Checked<List<Product>>> search(ProductSearch search) async => switch (await mk.reply(SearchProducts(search))) {
    Pass(value: final Product product) => Pass([product]),
    Pass() => const Pass([]),
    Fail(:final issues) => Fail(issues),
  };

  /// Gives the next answer of [mk]. A `Pass` with a product gives a list with that product. A `Pass` with `null`
  /// gives an empty list.
  @override
  Future<Checked<List<Product>>> all() async => switch (await mk.reply(AllProducts())) {
    Pass(value: final Product product) => Pass([product]),
    Pass() => const Pass([]),
    Fail(:final issues) => Fail(issues),
  };

  /// Gives the next answer of [mk]. A `Pass` with any value tells that the product is deleted.
  @override
  Future<Checked<void>> delete(Product product) async => switch (await mk.reply(DeleteProduct(product))) {
    Pass() => Checked.ok,
    Fail(:final issues) => Fail(issues),
  };
}
