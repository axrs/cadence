/// The rules of the fields of a product.
///
/// A rule is a `const` value. The incoming and the outgoing contracts use the same rules, so the limits agree.
library;

import 'package:cadence_contract/cadence_contract.dart';

/// The rules of the fields of a product. The incoming contracts and the outgoing contracts use the same rules.
abstract final class ProductRules {
  /// The public id of a product, for example `prd_1`.
  static const id = TextRule(
    maxLength: 36,
    pattern: r'^prd_[A-Za-z0-9]{1,32}$',
    patternName: 'product_id',
    examples: ['prd_1'],
  );

  /// The stock keeping unit, for example `LAMP-01`.
  static const sku = TextRule(
    maxLength: 32,
    pattern: r'^[A-Z0-9][A-Z0-9-]{1,31}$',
    patternName: 'sku',
    examples: ['LAMP-01'],
  );

  /// The name of a product.
  static const name = TextRule(trim: true, minLength: 1, maxLength: 120);

  /// The description of a product.
  static const description = TextRule(maxLength: 2000);
}
