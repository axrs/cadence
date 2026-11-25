/// The rules of the fields of an amount of money.
///
/// A rule is a `const` value. The incoming and the outgoing contracts use the same rules, so the limits agree.
library;

import 'package:cadence_contract/cadence_contract.dart';

/// The rules of the fields of an amount of money.
abstract final class MoneyRules {
  /// A decimal text with two decimal places, for example `19.95`.
  ///
  /// The amount is a text, so its value does not change as a floating point number.
  static const amount = TextRule(
    maxLength: 13,
    pattern: r'^(0|[1-9][0-9]{0,9})\.[0-9]{2}$',
    patternName: 'amount',
    examples: ['19.95'],
  );

  /// An ISO 4217 currency code, for example `EUR`.
  static const currency = TextRule(maxLength: 3, pattern: r'^[A-Z]{3}$', patternName: 'currency', examples: ['EUR']);
}
