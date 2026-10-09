// GENERATED CODE. Do not change this file. Run build_runner to write it again.

part of 'get_product.dart';

/// The request contract `IncomingGetProduct` of [IncomingGetProduct].
const _$IncomingGetProductContract = RequestContract<IncomingGetProduct>(
  name: 'IncomingGetProduct',
  read: _$IncomingGetProductRead,
);

Checked<IncomingGetProduct> _$IncomingGetProductRead(RequestReader r) {
  final productId = r.path('productId', ProductRules.id);
  final include = r.queryOr('include', IncomingGetProduct.includeRule, const <ProductInclude>{}.toList());
  return r.build(() => IncomingGetProduct(productId: productId(), include: include().toSet()));
}
