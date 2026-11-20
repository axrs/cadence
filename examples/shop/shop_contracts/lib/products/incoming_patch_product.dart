/// The incoming contract and the endpoint of `PatchProduct`.
///
/// The endpoint shows a JSON merge patch (RFC 7396): a missing field keeps its value, `null` clears it, and a value
/// sets it. The amount and the currency of the price are a group. The handler is `PatchProductHandler` in
/// `shop_service`.
library;

import 'package:cadence_contract/cadence_contract.dart';

import '../rules/money_rules.dart';
import '../rules/product_rules.dart';
import 'create_product.dart';
import 'outgoing_product.dart';

/// A request to change some fields of a product.
final class IncomingPatchProduct {
  /// Makes the request. Each field that the client does not send is `Patch.absent()`.
  const IncomingPatchProduct({
    required this.productId,
    this.name = const Patch.absent(),
    this.description = const Patch.absent(),
    this.price = const Patch.absent(),
  });

  /// The public id of the product.
  final String productId;

  /// The new name. A product must have a name, so the name cannot be cleared.
  final Patch<String> name;

  /// The new description. `null` clears it.
  final Patch<String> description;

  /// The new price. A price with no amount and no currency is `Patch.absent()`.
  final Patch<IncomingMoney> price;

  /// The contract of the request: the id in the path, and the merge patch in the body.
  static const contract = RequestContract<IncomingPatchProduct>(
    name: 'IncomingPatchProduct',
    read: _read,
    toRequest: _toRequest,
    body: .required,
  );

  /// The rule of the body. Each field is optional.
  static const _body = ObjectRule<_Fields>(_readBody);

  /// The rule of the price in a patch: the amount and the currency together, or neither.
  static const _price = ObjectRule<IncomingMoney?>(_readPrice);

  static Checked<IncomingPatchProduct> _read(RequestReader r) {
    final productId = r.path('productId', ProductRules.id);
    final body = r.body(_body);
    return r.build(() {
      final (:name, :description, :price) = body.value;
      return IncomingPatchProduct(productId: productId.value, name: name, description: description, price: price);
    });
  }

  static Checked<_Fields> _readBody(ObjectReader f) {
    final name = f.patch('name', ProductRules.name);
    final description = f.patch('description', ProductRules.description, clearable: true);
    final price = f.patch('price', _price);
    return f.build(
      () => (
        name: name.value,
        description: description.value,
        // An empty price changes nothing.
        price: price.value.fold(
          absent: Patch<IncomingMoney>.absent,
          cleared: Patch<IncomingMoney>.absent,
          set: (money) => money == null ? const .absent() : .set(money),
        ),
      ),
    );
  }

  /// Reads a price of a patch. A partial price is `Inconsistent`, with the rule `together`.
  static Checked<IncomingMoney?> _readPrice(ObjectReader f) {
    final amount = f.patch('amount', MoneyRules.amount);
    final currency = f.patch('currency', MoneyRules.currency);
    f.together(const ['amount', 'currency']);
    return f.build(() {
      if ((amount.value, currency.value) case (PatchSet(value: final decimal), PatchSet(value: final code))) {
        return IncomingMoney(amount: decimal, currency: code);
      }
      return null;
    });
  }

  /// Gives the parts of the request that a client sends for [v]. The test of the contract parses them again.
  static ClientRequestParts _toRequest(IncomingPatchProduct v) => .new(
    path: {'productId': v.productId},
    body: {
      ...v.name.entry('name'),
      ...v.description.entry('description'),
      ...v.price.entry('price', toData: (price) => price.toData()),
    },
  );

  /// `PATCH /products/:productId`: changes some fields of a product.
  ///
  /// The body is a JSON merge patch, as `application/merge-patch+json` or `application/json`. A `200` has the
  /// product with its new `ETag`. A missing product is `404`, and a discontinued product is `410`.
  ///
  /// The caller must be catalog staff with the scope `products:write`. The role must permit `products.create`, and
  /// `products.publish` for a published product. Else the response is `403` with `Forbidden`.
  static const endpoint = Endpoint.patch(
    '/products/:productId',
    name: 'PatchProduct',
    incoming: IncomingPatchProduct.contract,
    authentication: .required,
    access: Access(scopes: {'products:write'}, permissions: {'products.create', 'products.publish'}),
    idempotency: Idempotency.notApplicable(reason: 'The same merge patch gives the same product each time.'),
    description: 'Change some fields of a product.',
    responses: {
      200: ResponseSpec.of(OutgoingProduct.contract, headers: {'etag', 'last-modified'}),
    },
    // The update of the store can give these kinds, so the endpoint declares them.
    issues: {NotFound.info, Gone.info, PreconditionFailed.info, SkuTaken.info, Forbidden.info},
    untested: {
      PreconditionFailed.info:
          'The store gives PreconditionFailed only if an other request changes the product between the load and the '
          'update. The test of UpdateProduct covers it.',
      SkuTaken.info: 'A patch has no SKU, so the update keeps the SKU of the product.',
    },
  );
}

/// The fields of the body of `PatchProduct`, before the request adds the id of the path.
typedef _Fields = ({Patch<String> name, Patch<String> description, Patch<IncomingMoney> price});
