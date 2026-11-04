// GENERATED CODE. Do not change this file. Run build_runner to write it again.
// A class that does not use its members mixin leaves the mixin unused.
// ignore_for_file: unused_element

part of 'outgoing_money.dart';

/// The contract `OutgoingMoney` of [OutgoingMoney].
const _$OutgoingMoneyContract = Contract<OutgoingMoney>(
  name: 'OutgoingMoney',
  schema: ObjectRule(_$OutgoingMoneyRead),
  toData: _$OutgoingMoneyToData,
);

Checked<OutgoingMoney> _$OutgoingMoneyRead(ObjectReader f) {
  final amount = f.required('amount', const Described(MoneyRules.amount, 'The decimal amount, for example `19.95`.'));
  final currency = f.required(
    'currency',
    const Described(MoneyRules.currency, 'The ISO 4217 currency code, for example `EUR`.'),
  );
  return f.build(() => OutgoingMoney(amount: amount.value, currency: currency.value));
}

Object? _$OutgoingMoneyToData(OutgoingMoney value) => {
  'amount': value.amount,
  'currency': value.currency,
};

/// The members of [OutgoingMoney]: `==`, `hashCode`, `toString` and `copyWith`. Mix it in to use them.
mixin _$OutgoingMoneyMembers {
  /// The value as a [OutgoingMoney]. Only [OutgoingMoney] mixes in this mixin.
  OutgoingMoney get _$value => this as OutgoingMoney;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is OutgoingMoney && other.amount == _$value.amount && other.currency == _$value.currency;

  @override
  int get hashCode => Object.hashAll([_$value.amount, _$value.currency]);

  @override
  String toString() => 'OutgoingMoney(amount: ${_$value.amount}, currency: ${_$value.currency})';

  /// Gives a copy of the value. Each value that you give replaces the value of its field.
  OutgoingMoney copyWith({
    String? amount,
    String? currency,
  }) => OutgoingMoney(
    amount: amount ?? _$value.amount,
    currency: currency ?? _$value.currency,
  );
}
