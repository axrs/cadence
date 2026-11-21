/// The store of the suppliers.
///
/// `CreateProductHandler` reads the supplier of a new product, and refuses a supplier that is not active.
library;

import 'package:cadence_contract/cadence_contract.dart';

import 'product.dart';
import 'product_draft_rules.dart';

/// Reads the suppliers.
abstract interface class SupplierStore {
  /// Gives the supplier [id], or `null` if there is no supplier with this id.
  Future<Checked<Supplier?>> findById(SupplierId id);
}

/// A [SupplierStore] in memory with fixed suppliers. The suppliers do not change, so the store needs no transaction.
final class InMemorySupplierStore implements SupplierStore {
  /// Makes the store with the [suppliers].
  const InMemorySupplierStore(this.suppliers);

  /// The store of the local server: one active supplier and one supplier that is not active.
  const InMemorySupplierStore.local() : suppliers = localSuppliers;

  /// The suppliers of the local server.
  static const localSuppliers = [
    Supplier(SupplierId('4f1c2a9e-8b3d-4c6e-9a7f-1d2e3f4a5b6c')),
    Supplier(SupplierId('9b8e7d6c-5a4f-4e3d-8c2b-1a0f9e8d7c6b'), active: false),
  ];

  /// The suppliers.
  final List<Supplier> suppliers;

  @override
  Future<Checked<Supplier?>> findById(SupplierId id) async =>
      Pass(suppliers.where((supplier) => supplier.id == id).firstOrNull);
}
