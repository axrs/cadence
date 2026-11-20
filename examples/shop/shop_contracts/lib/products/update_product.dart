/// The incoming contract and the endpoint of `UpdateProduct`.
///
/// The endpoint shows a required `If-Match` and a full replacement of the fields. The handler is
/// `UpdateProductHandler` in `shop_service`.
library;

import 'package:cadence_contract/cadence_contract.dart';

import '../rules/product_rules.dart';
import 'create_product.dart';
import 'outgoing_product.dart';

/// The states that a client can give to a product that is there.
enum IncomingUpdateStatus {
  /// The product is not public.
  draft,

  /// The product is public.
  published,

  /// The product is not sold now. `GetProduct` gives `410`, and the product cannot change again.
  discontinued,
}

/// A request to replace the fields of a product. The SKU and the supplier do not change.
final class IncomingUpdateProduct {
  /// Makes the request.
  const IncomingUpdateProduct({
    required this.productId,
    required this.name,
    this.description,
    required this.price,
    required this.status,
  });

  /// The public id of the product.
  final String productId;

  /// The new name.
  final String name;

  /// The new description, or `null` for no description.
  final String? description;

  /// The new price for a customer.
  final IncomingMoney price;

  /// The new state.
  final IncomingUpdateStatus status;

  /// The contract of the request: the id in the path, and the fields in the body.
  static const contract = RequestContract<IncomingUpdateProduct>(
    name: 'IncomingUpdateProduct',
    read: _read,
    toRequest: _toRequest,
    body: .required,
  );

  /// The rule of the body: a JSON object with the fields that a client can change.
  static const _body = ObjectRule<_Fields>(_readBody);

  /// Reads the request: the product id of the path and the body. `build` gives each issue of the two parts together.
  static Checked<IncomingUpdateProduct> _read(RequestReader r) {
    final productId = r.path('productId', ProductRules.id);
    final body = r.body(_body);
    return r.build(() {
      final (:name, :description, :price, :status) = body.value;
      return IncomingUpdateProduct(
        productId: productId.value,
        name: name,
        description: description,
        price: price,
        status: status,
      );
    });
  }

  /// Reads the fields of the body. An issue of a field has its pointer, for example `/body/status`.
  static Checked<_Fields> _readBody(ObjectReader f) {
    final name = f.required('name', ProductRules.name);
    final description = f.optional('description', ProductRules.description);
    final price = f.required('price', IncomingMoney.rule);
    final status = f.required('status', const Choice(IncomingUpdateStatus.values));
    return f.build(() => (name: name.value, description: description.value, price: price.value, status: status.value));
  }

  /// Gives the parts of the request that a client sends for [v]. The test of the contract parses them again.
  static ClientRequestParts _toRequest(IncomingUpdateProduct v) => ClientRequestParts(
    path: {'productId': v.productId},
    body: {'name': v.name, 'description': ?v.description, 'price': v.price.toData(), 'status': v.status.name},
  );
}

/// The fields of the body of `UpdateProduct`, before the request adds the id of the path.
typedef _Fields = ({String name, String? description, IncomingMoney price, IncomingUpdateStatus status});

/// `PUT /products/:productId`: replaces the fields of a product.
///
/// The request must have `If-Match` with the current `ETag`. If it has no `If-Match`, the response is `428`. If the
/// tag is not current, the response is `412`, and the product does not change. A `200` has the product with its
/// new `ETag`. A discontinued product is `410`.
///
/// The caller must be catalog staff with the scope `products:write`. The role must permit `products.create`. If the
/// product is published or discontinued, or the request makes it so, the role must also permit `products.publish`.
/// Else the response is `403` with `Forbidden`.
const updateProduct = Endpoint<IncomingUpdateProduct>.put(
  '/products/:productId',
  name: 'UpdateProduct',
  incoming: IncomingUpdateProduct.contract,
  authentication: .required,
  access: Access(scopes: {'products:write'}, permissions: {'products.create', 'products.publish'}),
  description: 'Replace the fields of a product.',
  responses: {
    200: ResponseSpec.of(OutgoingProduct.contract, headers: {'etag', 'last-modified'}),
  },
  // The update of the store can give SkuTaken, so the endpoint declares it.
  issues: {NotFound.info, Gone.info, PreconditionFailed.info, SkuTaken.info, Forbidden.info},
  untested: {
    SkuTaken.info:
        'The incoming contract has no SKU, so an update keeps the SKU of the product. No test can make the store '
        'give SkuTaken for this endpoint.',
  },
);
