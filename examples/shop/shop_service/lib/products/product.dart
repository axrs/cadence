/// The internal model of a product.
///
/// The handlers and the stores use this model. It has internal fields, for example `costPrice`, that no response
/// shows. `product_responses.dart` changes it into the public form.
library;

/// The id of a product, for example `prd_1`.
extension type const ProductId(String value) implements Object {}

/// The stock keeping unit of a product, for example `LAMP-01`.
extension type const Sku(String value) implements Object {}

/// The id of a supplier, a UUID.
extension type const SupplierId(String value) implements Object {}

/// The state of a product in the catalog.
enum ProductStatus {
  /// The product is not ready. A client cannot see it.
  draft,

  /// A client can see and buy the product.
  published,

  /// The product is not for sale now.
  discontinued,
}

/// An amount of money in minor units, for example cents.
///
/// The example uses two decimal places for each currency.
final class Money {
  /// Makes the amount [minor] in the [currency].
  const Money.minor(this.minor, this.currency);

  /// Makes the amount from a decimal text with two decimal places, for example `19.95`.
  ///
  /// Use it only for a text that `MoneyRules.amount` accepted. Then the minor units are the text with no point.
  Money.decimal(String amount, this.currency) : minor = int.parse(amount.replaceFirst('.', ''));

  /// The amount in minor units.
  final int minor;

  /// The ISO 4217 currency code.
  final String currency;

  /// The amount as a decimal text with two decimal places, for example `19.95`.
  String toDecimalString() {
    final cents = minor.remainder(100).abs().toString().padLeft(2, '0');
    return '${minor < 0 ? '-' : ''}${minor.abs() ~/ 100}.$cents';
  }

  @override
  bool operator ==(Object other) => other is Money && other.minor == minor && other.currency == currency;

  @override
  int get hashCode => Object.hash(minor, currency);

  @override
  String toString() => '${toDecimalString()} $currency';
}

/// An image of a product.
final class ProductImage {
  /// Makes the image.
  const ProductImage({required this.url, this.alt});

  /// The HTTPS address of the image.
  final String url;

  /// The text that describes the image, or `null`.
  final String? alt;
}

/// A product, as the service keeps it. Some fields are internal, so do not send this type to a client.
///
/// Use `toOutgoingProduct` to make the public form.
final class Product {
  /// Makes the product.
  const Product({
    required this.id,
    required this.sku,
    required this.name,
    required this.description,
    required this.price,
    required this.costPrice,
    required this.supplierId,
    required this.status,
    required this.images,
    required this.version,
    required this.createdAt,
    required this.updatedAt,
  });

  /// The id.
  final ProductId id;

  /// The stock keeping unit.
  final Sku sku;

  /// The name.
  final String name;

  /// The description, or `null`.
  final String? description;

  /// The price for a customer.
  final Money price;

  /// The price that the shop pays. This field is internal.
  final Money costPrice;

  /// The supplier. This field is internal.
  final SupplierId supplierId;

  /// The state in the catalog.
  final ProductStatus status;

  /// The images.
  final List<ProductImage> images;

  /// The version for optimistic concurrency. Each change adds one. The `ETag` uses it.
  final int version;

  /// The time when the product was made.
  final DateTime createdAt;

  /// The time of the last change.
  final DateTime updatedAt;
}
