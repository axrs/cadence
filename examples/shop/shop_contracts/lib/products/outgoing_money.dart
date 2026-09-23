/// The outgoing contract of an amount of money.
library;

import 'package:cadence_contract/cadence_contract.dart';

import '../rules/money_rules.dart';

/// An amount of money in a response.
final class OutgoingMoney {
  /// Makes the amount.
  const OutgoingMoney({required this.amount, required this.currency});

  /// The decimal amount, for example `19.95`.
  final String amount;

  /// The ISO 4217 currency code, for example `EUR`.
  final String currency;

  /// The contract of an amount of money.
  static const contract = Contract<OutgoingMoney>(name: 'OutgoingMoney', schema: ObjectRule(_read), toData: _toData);

  static Checked<OutgoingMoney> _read(ObjectReader f) {
    final amount = f.required('amount', MoneyRules.amount);
    final currency = f.required('currency', MoneyRules.currency);
    return f.build(() => OutgoingMoney(amount: amount(), currency: currency()));
  }

  static Object? _toData(OutgoingMoney m) => {'amount': m.amount, 'currency': m.currency};
}
