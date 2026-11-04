// GENERATED CODE. Do not change this file. Run build_runner to write it again.
// A class that does not use its members mixin leaves the mixin unused.
// ignore_for_file: unused_element

part of 'delete_product.dart';

/// The request contract `IncomingDeleteProduct` of [IncomingDeleteProduct].
const _$IncomingDeleteProductContract = RequestContract<IncomingDeleteProduct>(
  name: 'IncomingDeleteProduct',
  read: _$IncomingDeleteProductRead,
  toRequest: _$IncomingDeleteProductToRequest,
);

Checked<IncomingDeleteProduct> _$IncomingDeleteProductRead(RequestReader r) {
  final productId = r.path('productId', const Described(ProductRules.id, 'The public id of the product.'));
  return r.build(() => IncomingDeleteProduct(productId: productId.value));
}

/// Gives the parts of a request for [value], for a client.
ClientRequestParts _$IncomingDeleteProductToRequest(IncomingDeleteProduct value) => ClientRequestParts(
  path: {
    'productId': RequestText.of(value.productId)!,
  },
);

/// The members of [IncomingDeleteProduct]: `==`, `hashCode`, `toString` and `copyWith`. Mix it in to use them.
mixin _$IncomingDeleteProductMembers {
  /// The value as a [IncomingDeleteProduct]. Only [IncomingDeleteProduct] mixes in this mixin.
  IncomingDeleteProduct get _$value => this as IncomingDeleteProduct;

  @override
  bool operator ==(Object other) =>
      identical(this, other) || other is IncomingDeleteProduct && other.productId == _$value.productId;

  @override
  int get hashCode => Object.hashAll([_$value.productId]);

  @override
  String toString() => 'IncomingDeleteProduct(productId: ${_$value.productId})';

  /// Gives a copy of the value. Each value that you give replaces the value of its field.
  IncomingDeleteProduct copyWith({
    String? productId,
  }) => IncomingDeleteProduct(
    productId: productId ?? _$value.productId,
  );
}
