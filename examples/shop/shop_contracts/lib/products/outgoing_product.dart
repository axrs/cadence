/// The outgoing contract of a product (v1).
library;

import 'package:cadence_contract/cadence_contract.dart';

import '../rules/product_rules.dart';
import 'outgoing_money.dart';

/// A product in a response.
final class OutgoingProduct {
  /// Makes the product.
  const OutgoingProduct({
    required this.id,
    required this.sku,
    required this.name,
    required this.description,
    required this.price,
    required this.images,
    required this.updatedAt,
  });

  /// The public id, for example `prd_1`.
  final String id;

  /// The stock keeping unit.
  final String sku;

  /// The name.
  final String name;

  /// The description, or `null` if the product has no description.
  final String? description;

  /// The price.
  final OutgoingMoney price;

  /// The images, or `null` if the request did not ask for them with `?include=images`.
  final List<OutgoingImage>? images;

  /// The time of the last change.
  final DateTime updatedAt;

  /// The contract of a product.
  static const contract = Contract<OutgoingProduct>(
    name: 'OutgoingProduct',
    schema: ObjectRule(_read),
    toData: _toData,
  );

  static Checked<OutgoingProduct> _read(ObjectReader f) {
    final id = f.required('id', ProductRules.id);
    final sku = f.required('sku', ProductRules.sku);
    final name = f.required('name', ProductRules.name);
    final description = f.nullable('description', ProductRules.description);
    final price = f.required('price', OutgoingMoney.contract.schema);
    final images = f.nullable('images', Many(OutgoingImage.contract.schema, maxItems: 20));
    final updatedAt = f.required('updatedAt', const Timestamp());
    return f.build(
      () => OutgoingProduct(
        id: id(),
        sku: sku(),
        name: name(),
        description: description(),
        price: price(),
        images: images(),
        updatedAt: updatedAt(),
      ),
    );
  }

  static Object? _toData(OutgoingProduct p) => {
    'id': p.id,
    'sku': p.sku,
    'name': p.name,
    'description': p.description,
    'price': OutgoingMoney.contract.toData(p.price),
    'images': p.images?.map(OutgoingImage.contract.toData).toList(),
    'updatedAt': DataTimestamp(p.updatedAt),
  };
}

/// An image of a product in a response.
final class OutgoingImage {
  /// Makes the image.
  const OutgoingImage({required this.url, required this.alt});

  /// The HTTPS address of the image.
  final String url;

  /// The text that describes the image, or `null`.
  final String? alt;

  /// The contract of an image.
  static const contract = Contract<OutgoingImage>(name: 'OutgoingImage', schema: ObjectRule(_read), toData: _toData);

  static Checked<OutgoingImage> _read(ObjectReader f) {
    final url = f.required('url', const TextRule.uri(schemes: {'https'}, maxLength: 2048));
    final alt = f.nullable('alt', const TextRule(maxLength: 300));
    return f.build(() => OutgoingImage(url: url(), alt: alt()));
  }

  static Object? _toData(OutgoingImage i) => {'url': i.url, 'alt': i.alt};
}
