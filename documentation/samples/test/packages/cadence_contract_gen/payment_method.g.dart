// GENERATED CODE. Do not change this file. Run build_runner to write it again.
// A class that does not use its members mixin leaves the mixin unused.
// ignore_for_file: unused_element

part of 'payment_method.dart';

/// The contract of the union [IncomingPaymentMethod].
const _$IncomingPaymentMethodContract = Contract<IncomingPaymentMethod>(
  name: 'IncomingPaymentMethod',
  schema: Union<IncomingPaymentMethod>('type', {
    'card': ObjectRule<IncomingPaymentMethod>(_$CardPaymentRead),
  }, unknown: IncomingPaymentMethod.other),
  toData: _$IncomingPaymentMethodToData,
);

Object? _$IncomingPaymentMethodToData(IncomingPaymentMethod value) => switch (value) {
  final CardPayment variant => {'type': 'card', ..._$CardPaymentToData(variant)},
  final OtherPayment variant => variant.toData(),
};

/// Reads the variant [CardPayment] of a union.
Checked<CardPayment> _$CardPaymentRead(ObjectReader f) {
  final token = f.required('token', const SensitiveField(TextRule()));
  return f.build(() => CardPayment(token: token.value));
}

/// Gives the Data of the variant [CardPayment], with no discriminator.
Map<String, Object?> _$CardPaymentToData(CardPayment value) => {
  'token': value.token,
};

/// The members of [CardPayment]: `==`, `hashCode`, `toString` and `copyWith`. Mix it in to use them.
mixin _$CardPaymentMembers {
  /// The value as a [CardPayment]. Only [CardPayment] mixes in this mixin.
  CardPayment get _$value => this as CardPayment;

  @override
  bool operator ==(Object other) => identical(this, other) || other is CardPayment && other.token == _$value.token;

  @override
  int get hashCode => Object.hashAll([_$value.token]);

  @override
  String toString() => 'CardPayment(token: <redacted>)';

  /// Gives a copy of the value. Each value that you give replaces the value of its field.
  CardPayment copyWith({
    String? token,
  }) => CardPayment(
    token: token ?? _$value.token,
  );
}
