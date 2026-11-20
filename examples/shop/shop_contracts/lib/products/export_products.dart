/// The contracts and the endpoint of `ExportProducts`.
///
/// The export shows a route with no transaction: it reads the committed rows only. The handler is
/// `ExportProductsHandler` in `shop_service`.
library;

import 'package:cadence_contract/cadence_contract.dart';

import '../rules/product_rules.dart';
import 'outgoing_money.dart';

part 'export_products.g.dart';

/// The request of an export. It has no parameters.
@IncomingRequest(name: 'IncomingExportProducts')
final class IncomingExportProducts {
  /// Makes the request.
  const IncomingExportProducts();

  /// The contract of the request. It has no path parameters, no query and no body.
  static const contract = _$IncomingExportProductsContract;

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
@OutgoingContract(name: 'OutgoingExportedProduct')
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
  @Rule(ProductRules.id)
  final String id;

  /// The stock keeping unit.
  @Rule(ProductRules.sku)
  final String sku;

  /// The name.
  @Rule(ProductRules.name)
  final String name;

  /// The state.
  final OutgoingProductStatus status;

  /// The price.
  final OutgoingMoney price;

  /// The version. Each change adds one.
  @Rule(Integer(min: 1))
  final int version;

  /// The time of the last change.
  final DateTime updatedAt;

  /// The contract of a product in an export.
  static const contract = _$OutgoingExportedProductContract;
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

  /// Reads the export from its Data, for example in a client or a test.
  static Checked<OutgoingProductExport> _read(ObjectReader f) {
    final items = f.required('items', Many(OutgoingExportedProduct.contract.schema, maxItems: 10000));
    return f.build(() => OutgoingProductExport(items: items.value));
  }

  /// Gives the Data of the export. The codec of the response encodes it.
  static Object? _toData(OutgoingProductExport e) => {
    'items': e.items.map(OutgoingExportedProduct.contract.toData).toList(),
  };
}

/// `GET /exports/products`: gives each product, also the drafts and the discontinued products.
///
/// The route of the service reads the committed rows, with no transaction for the request. The export also gives
/// the drafts, so the caller must be catalog staff with the scope `products:write`, and the role must permit
/// `products.publish`. Else the response is `403` with `Forbidden`.
const exportProducts = Endpoint<IncomingExportProducts>.get(
  '/exports/products',
  name: 'ExportProducts',
  incoming: IncomingExportProducts.contract,
  authentication: .required,
  access: Access(scopes: {'products:write'}, permissions: {'products.publish'}),
  description: 'Export each product, with its state and its version.',
  responses: {200: ResponseSpec.of(OutgoingProductExport.contract)},
  issues: {Forbidden.info},
);
