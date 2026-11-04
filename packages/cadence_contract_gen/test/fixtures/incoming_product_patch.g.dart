// GENERATED CODE. Do not change this file. Run build_runner to write it again.
// A class that does not use its members mixin leaves the mixin unused.
// ignore_for_file: unused_element

part of 'incoming_product_patch.dart';

/// The contract `IncomingProductPatch` of [IncomingProductPatch].
const _$IncomingProductPatchContract = Contract<IncomingProductPatch>(
  name: 'IncomingProductPatch',
  schema: ObjectRule(_$IncomingProductPatchRead),
  toData: _$IncomingProductPatchToData,
);

Checked<IncomingProductPatch> _$IncomingProductPatchRead(ObjectReader f) {
  final name = f.patch(
    'name',
    const Described(TextRule(minLength: 1, maxLength: 50), 'The new name. A product must have a name.'),
  );
  final note = f.patch(
    'note',
    const Described(TextRule(maxLength: 200), 'The new note. `null` clears it.'),
    clearable: true,
  );
  final amount = f.patch('amount', const Described(Integer(min: 0), 'The new amount in minor units.'), clearable: true);
  final currency = f.patch(
    'currency_code',
    const Described(TextRule(pattern: r'^[A-Z]{3}$', patternName: 'currency'), 'The new currency.'),
    clearable: true,
  );
  final remindAt = f.patch(
    'remindAt',
    const Described(Timestamp(), 'The new time of the reminder. `null` clears it.'),
    clearable: true,
  );
  f.together(const ['amount', 'currency_code']);
  return f.build(
    () => IncomingProductPatch(
      name: name.value,
      note: note.value,
      amount: amount.value,
      currency: currency.value,
      remindAt: remindAt.value,
    ),
  );
}

Object? _$IncomingProductPatchToData(IncomingProductPatch value) => {
  ...value.name.entry('name'),
  ...value.note.entry('note'),
  ...value.amount.entry('amount'),
  ...value.currency.entry('currency_code'),
  ...value.remindAt.entry('remindAt', toData: (item) => item == null ? null : DataTimestamp(item)),
};

/// The members of [IncomingProductPatch]: `==`, `hashCode`, `toString` and `copyWith`. Mix it in to use them.
mixin _$IncomingProductPatchMembers {
  /// The value as a [IncomingProductPatch]. Only [IncomingProductPatch] mixes in this mixin.
  IncomingProductPatch get _$value => this as IncomingProductPatch;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is IncomingProductPatch &&
          other.name == _$value.name &&
          other.note == _$value.note &&
          other.amount == _$value.amount &&
          other.currency == _$value.currency &&
          other.remindAt == _$value.remindAt;

  @override
  int get hashCode => Object.hashAll([_$value.name, _$value.note, _$value.amount, _$value.currency, _$value.remindAt]);

  @override
  String toString() =>
      'IncomingProductPatch(name: ${_$value.name}, note: ${_$value.note}, amount: ${_$value.amount}, currency: ${_$value.currency}, remindAt: ${_$value.remindAt})';

  /// Gives a copy of the value. Each value that you give replaces the value of its field.
  IncomingProductPatch copyWith({
    Patch<String>? name,
    Patch<String?>? note,
    Patch<int?>? amount,
    Patch<String?>? currency,
    Patch<DateTime?>? remindAt,
  }) => IncomingProductPatch(
    name: name ?? _$value.name,
    note: note ?? _$value.note,
    amount: amount ?? _$value.amount,
    currency: currency ?? _$value.currency,
    remindAt: remindAt ?? _$value.remindAt,
  );
}
