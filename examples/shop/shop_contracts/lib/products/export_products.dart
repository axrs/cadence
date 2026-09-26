/// The contracts and the endpoint of `ExportProducts`.
library;

import 'package:cadence_contract/cadence_contract.dart';

import '../rules/product_rules.dart';
import 'outgoing_money.dart';

/// The request of an export. It has no parameters.
final class IncomingExportProducts {
  /// Makes the request.
  const IncomingExportProducts();

  /// The contract of the request. It has no path parameters, no query and no body.
  static const contract = RequestContract<IncomingExportProducts>(
    name: 'IncomingExportProducts',
    read: _read,
    toRequest: _toRequest,
  );

  static Checked<IncomingExportProducts> _read(RequestReader r) => r.build(() => const IncomingExportProducts());

  static ClientRequestParts _toRequest(IncomingExportProducts v) => const ClientRequestParts();

  @override
  bool operator ==(Object other) => other is IncomingExportProducts;

  @override
  int get hashCode => (IncomingExportProducts).hashCode;

  @override
  String toString() => 'IncomingExportProducts()';
}

/// The state of a product in an export.
enum OutgoingProductStatus {
  /// The product is not public.
  draft,

  /// The product is public.
  published,

  /// The product is not for sale now.
  discontinued,
}

/// One product in an export. An export has all products, so it also has the state and the version.
final class OutgoingExportedProduct {
  /// Makes the product.
  const OutgoingExportedProduct({
    required this.id,
    required this.sku,
    required this.name,
    required this.status,
    required this.price,
    required this.version,
    required this.updatedAt,
  });

  /// The public id, for example `prd_1`.
  final String id;

  /// The stock keeping unit.
  final String sku;

  /// The name.
  final String name;

  /// The state.
  final OutgoingProductStatus status;

  /// The price.
  final OutgoingMoney price;

  /// The version. Each change adds one.
  final int version;

  /// The time of the last change.
  final DateTime updatedAt;

  /// The contract of a product in an export.
  static const contract = Contract<OutgoingExportedProduct>(
    name: 'OutgoingExportedProduct',
    schema: ObjectRule(_read),
    toData: _toData,
  );

  static Checked<OutgoingExportedProduct> _read(ObjectReader f) {
    final id = f.required('id', ProductRules.id);
    final sku = f.required('sku', ProductRules.sku);
    final name = f.required('name', ProductRules.name);
    final status = f.required('status', const Choice(OutgoingProductStatus.values));
    final price = f.required('price', OutgoingMoney.contract.schema);
    final version = f.required('version', const Integer(min: 1));
    final updatedAt = f.required('updatedAt', const Timestamp());
    return f.build(
      () => OutgoingExportedProduct(
        id: id(),
        sku: sku(),
        name: name(),
        status: status(),
        price: price(),
        version: version(),
        updatedAt: updatedAt(),
      ),
    );
  }

  static Object? _toData(OutgoingExportedProduct p) => {
    'id': p.id,
    'sku': p.sku,
    'name': p.name,
    'status': p.status.name,
    'price': OutgoingMoney.contract.toData(p.price),
    'version': p.version,
    'updatedAt': DataTimestamp(p.updatedAt),
  };
}

/// The result of an export: each product, in the sequence of the ids.
final class OutgoingProductExport {
  /// Makes the result.
  const OutgoingProductExport({required this.items});

  /// The products.
  final List<OutgoingExportedProduct> items;

  /// The contract of an export.
  static const contract = Contract<OutgoingProductExport>(
    name: 'OutgoingProductExport',
    schema: ObjectRule(_read),
    toData: _toData,
  );

  static Checked<OutgoingProductExport> _read(ObjectReader f) {
    final items = f.required('items', Many(OutgoingExportedProduct.contract.schema, maxItems: 10000));
    return f.build(() => OutgoingProductExport(items: items()));
  }

  static Object? _toData(OutgoingProductExport e) => {
    'items': e.items.map(OutgoingExportedProduct.contract.toData).toList(),
  };
}

/// `GET /exports/products`: gives each product, also the drafts and the discontinued products.
///
/// The route of the service reads the committed rows, with no transaction for the request. The endpoint has no
/// authentication. A later change adds it.
const exportProducts = Endpoint<IncomingExportProducts>.get(
  '/exports/products',
  name: 'ExportProducts',
  incoming: IncomingExportProducts.contract,
  authentication: Authentication.none,
  description: 'Export each product, with its state and its version.',
  responses: {200: ResponseSpec.of(OutgoingProductExport.contract)},
);
