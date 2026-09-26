/// The incoming contract, the endpoint and the issues of `CreateProduct`.
library;

import 'package:cadence_contract/cadence_contract.dart';

import '../rules/money_rules.dart';
import '../rules/product_rules.dart';
import 'outgoing_product.dart';

/// The states that a client can give to a new product. A client cannot make a discontinued product.
enum IncomingProductStatus {
  /// The product is not public. `GetProduct` gives `404`.
  draft,

  /// The product is public.
  published,
}

/// An amount of money in a request, for example `{"amount": "19.95", "currency": "EUR"}`.
final class IncomingMoney {
  /// Makes the amount.
  const IncomingMoney({required this.amount, required this.currency});

  /// The decimal amount with two decimal places, for example `19.95`.
  final String amount;

  /// The ISO 4217 currency code, for example `EUR`.
  final String currency;

  /// The rule of an amount of money.
  static const rule = ObjectRule<IncomingMoney>(_read);

  static Checked<IncomingMoney> _read(ObjectReader f) {
    final amount = f.required('amount', MoneyRules.amount);
    final currency = f.required('currency', MoneyRules.currency);
    return f.build(() => IncomingMoney(amount: amount(), currency: currency()));
  }

  /// The data of this amount.
  Map<String, Object?> toData() => {'amount': amount, 'currency': currency};
}

/// The body of a request to make a product.
final class IncomingCreateProduct {
  /// Makes the request.
  const IncomingCreateProduct({
    required this.sku,
    required this.name,
    this.description,
    required this.price,
    required this.supplierId,
    this.status = IncomingProductStatus.draft,
  });

  /// The stock keeping unit. It must be unique in the shop.
  final String sku;

  /// The name.
  final String name;

  /// The description, or `null`.
  final String? description;

  /// The price for a customer.
  final IncomingMoney price;

  /// The id of the supplier. The service keeps it, but a response never shows it.
  final String supplierId;

  /// The state of the new product. The default is [IncomingProductStatus.draft].
  final IncomingProductStatus status;

  /// The contract of the request. The request must have a body.
  static const contract = RequestContract<IncomingCreateProduct>(
    name: 'IncomingCreateProduct',
    read: _read,
    toRequest: _toRequest,
    body: BodyRule.required,
  );

  static const _body = ObjectRule<IncomingCreateProduct>(_readBody);

  static Checked<IncomingCreateProduct> _read(RequestReader r) {
    final body = r.body(_body);
    return r.build(() => body());
  }

  static Checked<IncomingCreateProduct> _readBody(ObjectReader f) {
    final sku = f.required('sku', ProductRules.sku);
    final name = f.required('name', ProductRules.name);
    final description = f.optional('description', ProductRules.description);
    final price = f.required('price', IncomingMoney.rule);
    final supplierId = f.required('supplierId', const Uuid());
    final status = f.withDefault('status', const Choice(IncomingProductStatus.values), IncomingProductStatus.draft);
    return f.build(
      () => IncomingCreateProduct(
        sku: sku(),
        name: name(),
        description: description(),
        price: price(),
        supplierId: supplierId(),
        status: status(),
      ),
    );
  }

  static ClientRequestParts _toRequest(IncomingCreateProduct v) => ClientRequestParts(
    body: {
      'sku': v.sku,
      'name': v.name,
      'description': ?v.description,
      'price': v.price.toData(),
      'supplierId': v.supplierId,
      'status': v.status.name,
    },
  );
}

/// An other product already has the SKU.
final class SkuTaken extends DomainIssue {
  /// Makes the kind for the [sku].
  const SkuTaken(this.sku);

  /// The public description of this kind.
  static const info = IssueInfo<SkuTaken>('shop.sku_taken', status: 409);

  /// The SKU that is not free.
  final String sku;

  @override
  IssueInfo<SkuTaken> get descriptor => info;

  @override
  Map<String, Object?> get params => {'sku': sku};
}

/// The scope of the idempotency keys of an endpoint with no authentication: one scope for all callers.
///
/// An anonymous caller has no subject, so the keys of all callers are in the subject `anonymous`. A key is a random
/// UUID, so two callers do not use the same key. A later change adds the authentication, and the default scope by subject.
const anonymousKeys = IdempotencyScope.by(_anonymous, name: 'anonymous');

String _anonymous(RequestParts parts) => 'anonymous';

/// `POST /products`: makes a product.
///
/// A `201` has the new product, its URI in `Location`, and its `ETag`. If the SKU is not free, the response is
/// `409` with `SkuTaken`.
///
/// The `Idempotency-Key` header is optional. With a key, a retry gets the same `201` with `Idempotent-Replayed: true`,
/// and the handler does not run again. With no key, a retry is a new request, so it gets `409` with `SkuTaken`.
/// The endpoint has no authentication, so all callers share one scope of keys. A later change adds the authentication.
const createProduct = Endpoint<IncomingCreateProduct>.post(
  '/products',
  name: 'CreateProduct',
  incoming: IncomingCreateProduct.contract,
  authentication: Authentication.none,
  idempotency: Idempotency.optional(scope: anonymousKeys),
  description: 'Make a product.',
  responses: {
    201: ResponseSpec.of(OutgoingProduct.contract, headers: {'location', 'etag'}),
  },
  issues: {SkuTaken.info},
);
