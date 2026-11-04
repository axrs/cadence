/// The incoming contract, the endpoint and the issues of `CreateProduct`.
///
/// `CreateProduct` shows the most features of the shop in one endpoint: a body with nested objects, domain issues,
/// permissions for each role, an optional idempotency key, and an event after the commit. The handler is
/// `CreateProductHandler` in `shop_service/lib/products/create_product_handler.dart`.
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

  /// Reads the object from its Data. Each field that is not valid gives an issue at its pointer.
  static Checked<IncomingMoney> _read(ObjectReader f) {
    final amount = f.required('amount', MoneyRules.amount);
    final currency = f.required('currency', MoneyRules.currency);
    return f.build(() => IncomingMoney(amount: amount.value, currency: currency.value));
  }

  /// The data of this amount.
  Map<String, Object?> toData() => {'amount': amount, 'currency': currency};
}

/// An image of a product in a request, for example `{"url": "https://cdn.example/lamp.jpg", "alt": "A lamp"}`.
final class IncomingImage {
  /// Makes the image.
  const IncomingImage({required this.url, required this.alt});

  /// The HTTPS address of the image.
  final String url;

  /// The text that describes the image.
  final String alt;

  /// The rule of an image.
  static const rule = ObjectRule<IncomingImage>(_read);

  /// The rule of the images of a product: ten or fewer, and each URL one time only.
  static const many = Many(rule, maxItems: 10, uniqueBy: 'url');

  /// Reads the object from its Data. Each field that is not valid gives an issue at its pointer.
  static Checked<IncomingImage> _read(ObjectReader f) {
    final url = f.required('url', const TextRule.uri(schemes: {'https'}, maxLength: 2048));
    final alt = f.required('alt', const TextRule(minLength: 1, maxLength: 200));
    return f.build(() => IncomingImage(url: url.value, alt: alt.value));
  }

  /// The data of this image.
  Map<String, Object?> toData() => {'url': url, 'alt': alt};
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
    this.images = const [],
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

  /// The images, in their order. A published product must have one image or more.
  final List<IncomingImage> images;

  /// The contract of the request. The request must have a body.
  static const contract = RequestContract<IncomingCreateProduct>(
    name: 'IncomingCreateProduct',
    read: _read,
    toRequest: _toRequest,
    body: .required,
  );

  /// The rule of the body: a JSON object with the fields of a product.
  static const _body = ObjectRule<IncomingCreateProduct>(_readBody);

  /// Reads the request. If the body is not valid, `build` gives each issue of the body.
  static Checked<IncomingCreateProduct> _read(RequestReader r) {
    final body = r.body(_body);
    return r.build(() => body.value);
  }

  /// Reads the fields of the body. An issue of a field has its pointer, for example `/body/price/amount`.
  static Checked<IncomingCreateProduct> _readBody(ObjectReader f) {
    final sku = f.required('sku', ProductRules.sku);
    final name = f.required('name', ProductRules.name);
    final description = f.optional('description', ProductRules.description);
    final price = f.required('price', IncomingMoney.rule);
    final supplierId = f.required('supplierId', const Uuid());
    final status = f.withDefault('status', const Choice(IncomingProductStatus.values), IncomingProductStatus.draft);
    final images = f.withDefault('images', IncomingImage.many, const <IncomingImage>[]);
    return f.build(
      () => IncomingCreateProduct(
        sku: sku.value,
        name: name.value,
        description: description.value,
        price: price.value,
        supplierId: supplierId.value,
        status: status.value,
        images: images.value,
      ),
    );
  }

  /// Gives the parts of the request that a client sends for [v]. The test of the contract parses them again.
  static ClientRequestParts _toRequest(IncomingCreateProduct v) => ClientRequestParts(
    body: {
      'sku': v.sku,
      'name': v.name,
      'description': ?v.description,
      'price': v.price.toData(),
      'supplierId': v.supplierId,
      'status': v.status.name,
      'images': [for (final image in v.images) image.toData()],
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

/// The supplier of a new product does not exist.
final class UnknownSupplier extends DomainIssue {
  /// Makes the kind for the [supplierId].
  const UnknownSupplier(this.supplierId);

  /// The public description of this kind.
  static const info = IssueInfo<UnknownSupplier>('shop.unknown_supplier', status: 400);

  /// The id that the request gave.
  final String supplierId;

  @override
  IssueInfo<UnknownSupplier> get descriptor => info;

  @override
  Map<String, Object?> get params => {'supplierId': supplierId};
}

/// The supplier of a new product exists, but it is not active.
final class SupplierInactive extends DomainIssue {
  /// Makes the kind for the [supplierId].
  const SupplierInactive(this.supplierId);

  /// The public description of this kind.
  static const info = IssueInfo<SupplierInactive>('shop.supplier_inactive', status: 409);

  /// The id of the supplier that is not active.
  final String supplierId;

  @override
  IssueInfo<SupplierInactive> get descriptor => info;

  @override
  Map<String, Object?> get params => {'supplierId': supplierId};
}

/// A published product must have one image or more.
final class PublishRequiresImage extends DomainIssue {
  /// Makes the kind.
  const PublishRequiresImage();

  /// The public description of this kind.
  static const info = IssueInfo<PublishRequiresImage>('shop.publish_requires_image', status: 400);

  @override
  IssueInfo<PublishRequiresImage> get descriptor => info;

  @override
  Map<String, Object?> get params => const {};
}

/// `POST /products`: makes a product.
///
/// The caller must be catalog staff with the scope `products:write`. The role must permit `products.create`, and
/// `products.publish` for a published product. Else the response is `403` with `Forbidden`.
///
/// A `201` has the new product, its URI in `Location`, and its `ETag`. If the SKU is not free, the response is
/// `409` with `SkuTaken`. The supplier must exist and be active, and a published product must have an image.
///
/// The `Idempotency-Key` header is optional. With a key, a retry gets the same `201` with `Idempotent-Replayed: true`,
/// and the handler does not run again. With no key, a retry is a new request, so it gets `409` with `SkuTaken`.
/// The keys of each caller are separate.
const createProduct = Endpoint<IncomingCreateProduct>.post(
  '/products',
  name: 'CreateProduct',
  incoming: IncomingCreateProduct.contract,
  authentication: .required,
  access: Access(scopes: {'products:write'}, permissions: {'products.create', 'products.publish'}),
  idempotency: Idempotency.optional(),
  description: 'Make a product.',
  responses: {
    201: ResponseSpec.of(OutgoingProduct.contract, headers: {'location', 'etag'}),
    // The rules give all their issues together. If a 400 issue is also there, the status is 400.
    400: ResponseSpec.problem(issues: {SkuTaken.info, SupplierInactive.info}),
  },
  issues: {SkuTaken.info, UnknownSupplier.info, SupplierInactive.info, PublishRequiresImage.info, Forbidden.info},
);
