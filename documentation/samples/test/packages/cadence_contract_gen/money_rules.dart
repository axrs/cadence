/// The rules of the fields of an amount of money, for the sample `outgoing_price.dart`.
library;

import 'package:cadence_contract/cadence_contract.dart';

/// The rules of the fields of an amount of money.
abstract final class MoneyRules {
  /// A decimal text with two decimal places, for example `19.95`.
  static const amount = TextRule(pattern: r'^(0|[1-9][0-9]{0,9})\.[0-9]{2}$', patternName: 'amount');

  /// An ISO 4217 currency code, for example `EUR`.
  static const currency = TextRule(pattern: r'^[A-Z]{3}$', patternName: 'currency');
}
