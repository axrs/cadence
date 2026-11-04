// GENERATED CODE. Do not change this file. Run build_runner to write it again.
// A class that does not use its members mixin leaves the mixin unused.
// ignore_for_file: unused_element

part of 'export_products.dart';

/// The request contract `IncomingExportProducts` of [IncomingExportProducts].
const _$IncomingExportProductsContract = RequestContract<IncomingExportProducts>(
  name: 'IncomingExportProducts',
  read: _$IncomingExportProductsRead,
  toRequest: _$IncomingExportProductsToRequest,
);

Checked<IncomingExportProducts> _$IncomingExportProductsRead(RequestReader r) {
  return r.build(() => const IncomingExportProducts());
}

/// Gives the parts of a request for [value], for a client.
ClientRequestParts _$IncomingExportProductsToRequest(IncomingExportProducts value) => const ClientRequestParts();

/// The members of [IncomingExportProducts]: `==`, `hashCode`, `toString` and `copyWith`. Mix it in to use them.
mixin _$IncomingExportProductsMembers {
  /// The value as a [IncomingExportProducts]. Only [IncomingExportProducts] mixes in this mixin.
  IncomingExportProducts get _$value => this as IncomingExportProducts;

  @override
  bool operator ==(Object other) => identical(this, other) || other is IncomingExportProducts;

  @override
  int get hashCode => (IncomingExportProducts).hashCode;

  @override
  String toString() => 'IncomingExportProducts()';

  /// Gives a copy of the value. Each value that you give replaces the value of its field.
  IncomingExportProducts copyWith() => const IncomingExportProducts();
}

/// The contract `OutgoingExportedProduct` of [OutgoingExportedProduct].
const _$OutgoingExportedProductContract = Contract<OutgoingExportedProduct>(
  name: 'OutgoingExportedProduct',
  schema: ObjectRule(_$OutgoingExportedProductRead),
  toData: _$OutgoingExportedProductToData,
);

Checked<OutgoingExportedProduct> _$OutgoingExportedProductRead(ObjectReader f) {
  final id = f.required('id', const Described(ProductRules.id, 'The public id, for example `prd_1`.'));
  final sku = f.required('sku', const Described(ProductRules.sku, 'The stock keeping unit.'));
  final name = f.required('name', const Described(ProductRules.name, 'The name.'));
  final status = f.required('status', const Described(Choice(OutgoingProductStatus.values), 'The state.'));
  final price = f.required('price', Described(OutgoingMoney.contract.schema, 'The price.'));
  final version = f.required('version', const Described(Integer(min: 1), 'The version. Each change adds one.'));
  final updatedAt = f.required('updatedAt', const Described(Timestamp(), 'The time of the last change.'));
  return f.build(
    () => OutgoingExportedProduct(
      id: id.value,
      sku: sku.value,
      name: name.value,
      status: status.value,
      price: price.value,
      version: version.value,
      updatedAt: updatedAt.value,
    ),
  );
}

Object? _$OutgoingExportedProductToData(OutgoingExportedProduct value) => {
  'id': value.id,
  'sku': value.sku,
  'name': value.name,
  'status': value.status.name,
  'price': OutgoingMoney.contract.toData(value.price),
  'version': value.version,
  'updatedAt': DataTimestamp(value.updatedAt),
};

/// The members of [OutgoingExportedProduct]: `==`, `hashCode`, `toString` and `copyWith`. Mix it in to use them.
mixin _$OutgoingExportedProductMembers {
  /// The value as a [OutgoingExportedProduct]. Only [OutgoingExportedProduct] mixes in this mixin.
  OutgoingExportedProduct get _$value => this as OutgoingExportedProduct;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is OutgoingExportedProduct &&
          other.id == _$value.id &&
          other.sku == _$value.sku &&
          other.name == _$value.name &&
          other.status == _$value.status &&
          other.price == _$value.price &&
          other.version == _$value.version &&
          other.updatedAt == _$value.updatedAt;

  @override
  int get hashCode => Object.hashAll([
    _$value.id,
    _$value.sku,
    _$value.name,
    _$value.status,
    _$value.price,
    _$value.version,
    _$value.updatedAt,
  ]);

  @override
  String toString() =>
      'OutgoingExportedProduct(id: ${_$value.id}, sku: ${_$value.sku}, name: ${_$value.name}, status: ${_$value.status}, price: ${_$value.price}, version: ${_$value.version}, updatedAt: ${_$value.updatedAt})';

  /// Gives a copy of the value. Each value that you give replaces the value of its field.
  OutgoingExportedProduct copyWith({
    String? id,
    String? sku,
    String? name,
    OutgoingProductStatus? status,
    OutgoingMoney? price,
    int? version,
    DateTime? updatedAt,
  }) => OutgoingExportedProduct(
    id: id ?? _$value.id,
    sku: sku ?? _$value.sku,
    name: name ?? _$value.name,
    status: status ?? _$value.status,
    price: price ?? _$value.price,
    version: version ?? _$value.version,
    updatedAt: updatedAt ?? _$value.updatedAt,
  );
}
