// The sample of a whole file in the README of `cadence_contract_gen`. The file `outgoing_price.g.dart` is the output
// of build_runner. Run `dart run build_runner build` in `documentation/samples` to write it again.
// #docregion file
import 'package:cadence_contract/cadence_contract.dart';

import 'money_rules.dart';

part 'outgoing_price.g.dart';

@OutgoingContract(name: 'OutgoingPrice')
final class OutgoingPrice {
  const OutgoingPrice({required this.amount, required this.currency});

  static const contract = _$OutgoingPriceContract;

  @Rule(MoneyRules.amount)
  final String amount;

  @WireKey('currency_code')
  @Rule(MoneyRules.currency)
  final String currency;
}
// #enddocregion file
