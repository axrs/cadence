// GENERATED CODE. Do not change this file. Run build_runner to write it again.
// A class that does not use its members mixin leaves the mixin unused.
// ignore_for_file: unused_element

part of 'outgoing_price.dart';

/// The contract `OutgoingPrice` of [OutgoingPrice].
const _$OutgoingPriceContract = Contract<OutgoingPrice>(
  name: 'OutgoingPrice',
  schema: ObjectRule(_$OutgoingPriceRead),
  toData: _$OutgoingPriceToData,
);

Checked<OutgoingPrice> _$OutgoingPriceRead(ObjectReader f) {
  final amount = f.required('amount', MoneyRules.amount);
  final currency = f.required('currency_code', MoneyRules.currency);
  return f.build(() => OutgoingPrice(amount: amount.value, currency: currency.value));
}

Object? _$OutgoingPriceToData(OutgoingPrice value) => {
  'amount': value.amount,
  'currency_code': value.currency,
};

/// The members of [OutgoingPrice]: `==`, `hashCode`, `toString` and `copyWith`. Mix it in to use them.
mixin _$OutgoingPriceMembers {
  /// The value as a [OutgoingPrice]. Only [OutgoingPrice] mixes in this mixin.
  OutgoingPrice get _$value => this as OutgoingPrice;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is OutgoingPrice && other.amount == _$value.amount && other.currency == _$value.currency;

  @override
  int get hashCode => Object.hashAll([_$value.amount, _$value.currency]);

  @override
  String toString() => 'OutgoingPrice(amount: ${_$value.amount}, currency: ${_$value.currency})';

  /// Gives a copy of the value. Each value that you give replaces the value of its field.
  OutgoingPrice copyWith({
    String? amount,
    String? currency,
  }) => OutgoingPrice(
    amount: amount ?? _$value.amount,
    currency: currency ?? _$value.currency,
  );
}
