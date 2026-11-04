// GENERATED CODE. Do not change this file. Run build_runner to write it again.
// A class that does not use its members mixin leaves the mixin unused.
// ignore_for_file: unused_element

part of 'refund_events.dart';

/// The contract `RefundRequested` of [RefundRequested].
const _$RefundRequestedContract = Contract<RefundRequested>(
  name: 'RefundRequested',
  schema: ObjectRule(_$RefundRequestedRead),
  toData: _$RefundRequestedToData,
);

Checked<RefundRequested> _$RefundRequestedRead(ObjectReader f) {
  final refundId = f.required(
    'refundId',
    const Described(_refundId, 'The id of the refund. The payment provider gets the effect id as its idempotency key.'),
  );
  final shopId = f.required('shopId', const Described(RefundRules.shopId, 'The id of the shop.'));
  final orderId = f.required('orderId', const Described(RefundRules.orderId, 'The id of the order.'));
  final total = f.required('total', Described(OutgoingMoney.contract.schema, 'The total of the refund.'));
  return f.build(
    () => RefundRequested(refundId: refundId.value, shopId: shopId.value, orderId: orderId.value, total: total.value),
  );
}

Object? _$RefundRequestedToData(RefundRequested value) => {
  'refundId': value.refundId,
  'shopId': value.shopId,
  'orderId': value.orderId,
  'total': OutgoingMoney.contract.toData(value.total),
};

/// The members of [RefundRequested]: `==`, `hashCode`, `toString` and `copyWith`. Mix it in to use them.
mixin _$RefundRequestedMembers {
  /// The value as a [RefundRequested]. Only [RefundRequested] mixes in this mixin.
  RefundRequested get _$value => this as RefundRequested;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is RefundRequested &&
          other.refundId == _$value.refundId &&
          other.shopId == _$value.shopId &&
          other.orderId == _$value.orderId &&
          other.total == _$value.total;

  @override
  int get hashCode => Object.hashAll([_$value.refundId, _$value.shopId, _$value.orderId, _$value.total]);

  @override
  String toString() =>
      'RefundRequested(refundId: ${_$value.refundId}, shopId: ${_$value.shopId}, orderId: ${_$value.orderId}, total: ${_$value.total})';

  /// Gives a copy of the value. Each value that you give replaces the value of its field.
  RefundRequested copyWith({
    String? refundId,
    String? shopId,
    String? orderId,
    OutgoingMoney? total,
  }) => RefundRequested(
    refundId: refundId ?? _$value.refundId,
    shopId: shopId ?? _$value.shopId,
    orderId: orderId ?? _$value.orderId,
    total: total ?? _$value.total,
  );
}

/// The contract `RefundApprovalRequested` of [RefundApprovalRequested].
const _$RefundApprovalRequestedContract = Contract<RefundApprovalRequested>(
  name: 'RefundApprovalRequested',
  schema: ObjectRule(_$RefundApprovalRequestedRead),
  toData: _$RefundApprovalRequestedToData,
);

Checked<RefundApprovalRequested> _$RefundApprovalRequestedRead(ObjectReader f) {
  final refundId = f.required('refundId', const Described(_refundId, 'The id of the refund.'));
  final shopId = f.required('shopId', const Described(RefundRules.shopId, 'The id of the shop.'));
  final orderId = f.required('orderId', const Described(RefundRules.orderId, 'The id of the order.'));
  final reasons = f.required(
    'reasons',
    const Described(
      Many(Choice(OutgoingApprovalReason.values), minItems: 1, unique: true),
      'Why the refund needs an approval.',
    ),
  );
  return f.build(
    () => RefundApprovalRequested(
      refundId: refundId.value,
      shopId: shopId.value,
      orderId: orderId.value,
      reasons: reasons.value,
    ),
  );
}

Object? _$RefundApprovalRequestedToData(RefundApprovalRequested value) => {
  'refundId': value.refundId,
  'shopId': value.shopId,
  'orderId': value.orderId,
  'reasons': value.reasons.map((item) => item.name).toList(),
};

/// The members of [RefundApprovalRequested]: `==`, `hashCode`, `toString` and `copyWith`. Mix it in to use them.
mixin _$RefundApprovalRequestedMembers {
  /// The value as a [RefundApprovalRequested]. Only [RefundApprovalRequested] mixes in this mixin.
  RefundApprovalRequested get _$value => this as RefundApprovalRequested;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is RefundApprovalRequested &&
          other.refundId == _$value.refundId &&
          other.shopId == _$value.shopId &&
          other.orderId == _$value.orderId &&
          ValueEquality.equals(other.reasons, _$value.reasons);

  @override
  int get hashCode =>
      Object.hashAll([_$value.refundId, _$value.shopId, _$value.orderId, ValueEquality.hash(_$value.reasons)]);

  @override
  String toString() =>
      'RefundApprovalRequested(refundId: ${_$value.refundId}, shopId: ${_$value.shopId}, orderId: ${_$value.orderId}, reasons: ${_$value.reasons})';

  /// Gives a copy of the value. Each value that you give replaces the value of its field.
  RefundApprovalRequested copyWith({
    String? refundId,
    String? shopId,
    String? orderId,
    List<OutgoingApprovalReason>? reasons,
  }) => RefundApprovalRequested(
    refundId: refundId ?? _$value.refundId,
    shopId: shopId ?? _$value.shopId,
    orderId: orderId ?? _$value.orderId,
    reasons: reasons ?? _$value.reasons,
  );
}
