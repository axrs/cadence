// GENERATED CODE. Do not change this file. Run build_runner to write it again.
// A class that does not use its members mixin leaves the mixin unused.
// ignore_for_file: unused_element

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

/// The members of [IncomingGetProduct]: `==`, `hashCode`, `toString` and `copyWith`. Mix it in to use them.
mixin _$IncomingGetProductMembers {
  /// The value as a [IncomingGetProduct]. Only [IncomingGetProduct] mixes in this mixin.
  IncomingGetProduct get _$value => this as IncomingGetProduct;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is IncomingGetProduct &&
          other.productId == _$value.productId &&
          ValueEquality.equals(other.include, _$value.include);

  @override
  int get hashCode => Object.hashAll([_$value.productId, ValueEquality.hash(_$value.include)]);

  @override
  String toString() => 'IncomingGetProduct(productId: ${_$value.productId}, include: ${_$value.include})';

  /// Gives a copy of the value. Each value that you give replaces the value of its field.
  IncomingGetProduct copyWith({
    String? productId,
    Set<ProductInclude>? include,
  }) => IncomingGetProduct(
    productId: productId ?? _$value.productId,
    include: include ?? _$value.include,
  );
}
