/// The outgoing contract of an amount of money.
///
/// The amount is a decimal text, for example `"19.95"`, so that no client changes it into a binary fraction.
library;

import 'package:cadence_contract/cadence_contract.dart';

import '../rules/money_rules.dart';

part 'outgoing_money.g.dart';

/// An amount of money in a response.
@OutgoingContract(name: 'OutgoingMoney')
final class OutgoingMoney {
  /// Makes the amount.
  const OutgoingMoney({required this.amount, required this.currency});

  /// The decimal amount, for example `19.95`.
  @Rule(MoneyRules.amount)
  final String amount;

  /// The ISO 4217 currency code, for example `EUR`.
  @Rule(MoneyRules.currency)
  final String currency;

  /// The contract of an amount of money.
  static const contract = _$OutgoingMoneyContract;
}
