// GENERATED CODE. Do not change this file. Run build_runner to write it again.
// A class that does not use its members mixin leaves the mixin unused.
// ignore_for_file: unused_element

part of 'outgoing_refund.dart';

/// The contract `OutgoingRefundLine` of [OutgoingRefundLine].
const _$OutgoingRefundLineContract = Contract<OutgoingRefundLine>(
  name: 'OutgoingRefundLine',
  schema: ObjectRule(_$OutgoingRefundLineRead),
  toData: _$OutgoingRefundLineToData,
);

Checked<OutgoingRefundLine> _$OutgoingRefundLineRead(ObjectReader f) {
  final lineId = f.required('lineId', const Described(RefundRules.lineId, 'The id of the line of the order.'));
  final quantity = f.required('quantity', const Described(Integer(min: 1), 'The quantity that the refund includes.'));
  final amount = f.required(
    'amount',
    Described(OutgoingMoney.contract.schema, 'The amount of the line in the refund.'),
  );
  return f.build(() => OutgoingRefundLine(lineId: lineId.value, quantity: quantity.value, amount: amount.value));
}

Object? _$OutgoingRefundLineToData(OutgoingRefundLine value) => {
  'lineId': value.lineId,
  'quantity': value.quantity,
  'amount': OutgoingMoney.contract.toData(value.amount),
};

/// The members of [OutgoingRefundLine]: `==`, `hashCode`, `toString` and `copyWith`. Mix it in to use them.
mixin _$OutgoingRefundLineMembers {
  /// The value as a [OutgoingRefundLine]. Only [OutgoingRefundLine] mixes in this mixin.
  OutgoingRefundLine get _$value => this as OutgoingRefundLine;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is OutgoingRefundLine &&
          other.lineId == _$value.lineId &&
          other.quantity == _$value.quantity &&
          other.amount == _$value.amount;

  @override
  int get hashCode => Object.hashAll([_$value.lineId, _$value.quantity, _$value.amount]);

  @override
  String toString() =>
      'OutgoingRefundLine(lineId: ${_$value.lineId}, quantity: ${_$value.quantity}, amount: ${_$value.amount})';

  /// Gives a copy of the value. Each value that you give replaces the value of its field.
  OutgoingRefundLine copyWith({
    String? lineId,
    int? quantity,
    OutgoingMoney? amount,
  }) => OutgoingRefundLine(
    lineId: lineId ?? _$value.lineId,
    quantity: quantity ?? _$value.quantity,
    amount: amount ?? _$value.amount,
  );
}

/// The contract `OutgoingApproval` of [OutgoingApproval].
const _$OutgoingApprovalContract = Contract<OutgoingApproval>(
  name: 'OutgoingApproval',
  schema: ObjectRule(_$OutgoingApprovalRead),
  toData: _$OutgoingApprovalToData,
);

Checked<OutgoingApproval> _$OutgoingApprovalRead(ObjectReader f) {
  final reasons = f.required(
    'reasons',
    const Described(
      Many(Choice(OutgoingApprovalReason.values), minItems: 1, unique: true),
      'The reasons, one or more.',
    ),
  );
  final requiredPermission = f.required(
    'requiredPermission',
    const Described(
      TextRule(minLength: 1, maxLength: 100),
      'The permission that a supervisor needs to approve the refund, for example `refunds.approve`.',
    ),
  );
  return f.build(() => OutgoingApproval(reasons: reasons.value, requiredPermission: requiredPermission.value));
}

Object? _$OutgoingApprovalToData(OutgoingApproval value) => {
  'reasons': value.reasons.map((item) => item.name).toList(),
  'requiredPermission': value.requiredPermission,
};

/// The members of [OutgoingApproval]: `==`, `hashCode`, `toString` and `copyWith`. Mix it in to use them.
mixin _$OutgoingApprovalMembers {
  /// The value as a [OutgoingApproval]. Only [OutgoingApproval] mixes in this mixin.
  OutgoingApproval get _$value => this as OutgoingApproval;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is OutgoingApproval &&
          ValueEquality.equals(other.reasons, _$value.reasons) &&
          other.requiredPermission == _$value.requiredPermission;

  @override
  int get hashCode => Object.hashAll([ValueEquality.hash(_$value.reasons), _$value.requiredPermission]);

  @override
  String toString() =>
      'OutgoingApproval(reasons: ${_$value.reasons}, requiredPermission: ${_$value.requiredPermission})';

  /// Gives a copy of the value. Each value that you give replaces the value of its field.
  OutgoingApproval copyWith({
    List<OutgoingApprovalReason>? reasons,
    String? requiredPermission,
  }) => OutgoingApproval(
    reasons: reasons ?? _$value.reasons,
    requiredPermission: requiredPermission ?? _$value.requiredPermission,
  );
}
