// GENERATED CODE. Do not change this file. Run build_runner to write it again.
// A class that does not use its members mixin leaves the mixin unused.
// ignore_for_file: unused_element

part of 'product_created.dart';

/// The contract `ProductCreated` of [ProductCreated].
const _$ProductCreatedContract = Contract<ProductCreated>(
  name: 'ProductCreated',
  schema: ObjectRule(_$ProductCreatedRead),
  toData: _$ProductCreatedToData,
);

Checked<ProductCreated> _$ProductCreatedRead(ObjectReader f) {
  final productId = f.required(
    'productId',
    const Described(ProductRules.id, 'The public id of the product, for example `prd_3`.'),
  );
  final sku = f.required('sku', const Described(ProductRules.sku, 'The stock keeping unit.'));
  final name = f.required('name', const Described(ProductRules.name, 'The name.'));
  final status = f.required(
    'status',
    const Described(Choice(EventProductStatus.values), 'The state of the product when the shop made it.'),
  );
  return f.build(
    () => ProductCreated(productId: productId.value, sku: sku.value, name: name.value, status: status.value),
  );
}

Object? _$ProductCreatedToData(ProductCreated value) => {
  'productId': value.productId,
  'sku': value.sku,
  'name': value.name,
  'status': value.status.name,
};

/// The members of [ProductCreated]: `==`, `hashCode`, `toString` and `copyWith`. Mix it in to use them.
mixin _$ProductCreatedMembers {
  /// The value as a [ProductCreated]. Only [ProductCreated] mixes in this mixin.
  ProductCreated get _$value => this as ProductCreated;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is ProductCreated &&
          other.productId == _$value.productId &&
          other.sku == _$value.sku &&
          other.name == _$value.name &&
          other.status == _$value.status;

  @override
  int get hashCode => Object.hashAll([_$value.productId, _$value.sku, _$value.name, _$value.status]);

  @override
  String toString() =>
      'ProductCreated(productId: ${_$value.productId}, sku: ${_$value.sku}, name: ${_$value.name}, status: ${_$value.status})';

  /// Gives a copy of the value. Each value that you give replaces the value of its field.
  ProductCreated copyWith({
    String? productId,
    String? sku,
    String? name,
    EventProductStatus? status,
  }) => ProductCreated(
    productId: productId ?? _$value.productId,
    sku: sku ?? _$value.sku,
    name: name ?? _$value.name,
    status: status ?? _$value.status,
  );
}
