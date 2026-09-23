/// The store of the products.
library;

import 'package:cadence_contract/cadence_contract.dart';
import 'package:shop_contracts/shop_contracts.dart';

import 'product.dart';

/// Reads the products.
abstract interface class ProductStore {
  /// Gives the product [id], or `null` if there is no product with this id.
  ///
  /// If a row does not agree with the row contract, gives a `Fail` with one `ContractViolation`.
  Future<Checked<Product?>> findById(ProductId id);
}

/// A [ProductStore] in memory. It keeps each product as a row, the same as a table of a database.
///
/// Each read parses the row with [row], so a bad row gives a `ContractViolation`, the same as a database row.
final class MemoryProductStore implements ProductStore {
  /// Makes the store with the products [seed].
  MemoryProductStore([Iterable<Product> seed = const []]) {
    seed.forEach(put);
  }

  final _rows = <String, Map<String, Object?>>{};

  /// The rule of a row of the table `products`. A row can have more columns, so the rule is not strict.
  static const row = ObjectRule<Product>(_read, strict: false);

  static Checked<Product> _read(ObjectReader f) {
    final id = f.required('product_id', const Mapped(ProductRules.id, ProductId.new));
    final sku = f.required('sku', const Mapped(ProductRules.sku, Sku.new));
    final name = f.required('name', ProductRules.name);
    final description = f.nullable('description', ProductRules.description);
    final price = f.required('price_minor', const Integer(min: 0));
    final cost = f.required('cost_minor', const Integer(min: 0));
    final currency = f.required('currency', MoneyRules.currency);
    final supplierId = f.required('supplier_id', const Mapped(Uuid(), SupplierId.new));
    final status = f.required('status', const Choice(ProductStatus.values));
    final version = f.required('version', const Integer(min: 1));
    final createdAt = f.required('created_at', const Timestamp());
    final updatedAt = f.required('updated_at', const Timestamp());
    return f.build(
      () => Product(
        id: id(),
        sku: sku(),
        name: name(),
        description: description(),
        price: Money.minor(price(), currency()),
        costPrice: Money.minor(cost(), currency()),
        supplierId: supplierId(),
        status: status(),
        images: const [],
        version: version(),
        createdAt: createdAt(),
        updatedAt: updatedAt(),
      ),
    );
  }

  /// The row of [product]. The row has no images, the same as the table `products`.
  static Map<String, Object?> toRow(Product product) => {
    'product_id': product.id.value,
    'sku': product.sku.value,
    'name': product.name,
    'description': product.description,
    'price_minor': product.price.minor,
    'cost_minor': product.costPrice.minor,
    'currency': product.price.currency,
    'supplier_id': product.supplierId.value,
    'status': product.status.name,
    'version': product.version,
    'created_at': DataTimestamp(product.createdAt),
    'updated_at': DataTimestamp(product.updatedAt),
  };

  /// Keeps [product]. It replaces a product with the same id.
  void put(Product product) => _rows[product.id.value] = toRow(product);

  /// Keeps [data] as the row of [id], with no check. Use it to test a bad row.
  void putRow(ProductId id, Map<String, Object?> data) => _rows[id.value] = data;

  @override
  Future<Checked<Product?>> findById(ProductId id) async => switch (_rows[id.value]) {
    null => const Pass(null),
    final data => row.parse(data, context: const ParseContext.row('products')),
  };
}
