/// The events of a refund.
library;

import 'package:cadence_contract/cadence_contract.dart';

import '../products/outgoing_money.dart';
import 'create_refund.dart' show RefundRules;
import 'outgoing_refund.dart' show OutgoingApprovalReason;

const _refundId = TextRule(pattern: r'^rfd_[A-Za-z0-9]{1,40}$', patternName: 'refund_id');

/// A refund was approved. The payment provider must pay it.
final class RefundRequested {
  /// Makes the event.
  const RefundRequested({required this.refundId, required this.shopId, required this.orderId, required this.total});

  /// The id of the refund. The payment provider gets the effect id as its idempotency key.
  final String refundId;

  /// The id of the shop.
  final String shopId;

  /// The id of the order.
  final String orderId;

  /// The total of the refund.
  final OutgoingMoney total;

  /// The contract of the event.
  static const contract = Contract<RefundRequested>(
    name: 'RefundRequested',
    schema: ObjectRule(_read),
    toData: _toData,
  );

  static Checked<RefundRequested> _read(ObjectReader f) {
    final refundId = f.required('refundId', _refundId);
    final shopId = f.required('shopId', RefundRules.shopId);
    final orderId = f.required('orderId', RefundRules.orderId);
    final total = f.required('total', OutgoingMoney.contract.schema);
    return f.build(() => RefundRequested(refundId: refundId(), shopId: shopId(), orderId: orderId(), total: total()));
  }

  static Object? _toData(RefundRequested e) => {
    'refundId': e.refundId,
    'shopId': e.shopId,
    'orderId': e.orderId,
    'total': OutgoingMoney.contract.toData(e.total),
  };

  @override
  String toString() => 'RefundRequested($refundId, $orderId)';
}

/// A refund waits for the approval of a supervisor. The supervisors of the shop must know.
final class RefundApprovalRequested {
  /// Makes the event.
  const RefundApprovalRequested({
    required this.refundId,
    required this.shopId,
    required this.orderId,
    required this.reasons,
  });

  /// The id of the refund.
  final String refundId;

  /// The id of the shop.
  final String shopId;

  /// The id of the order.
  final String orderId;

  /// Why the refund needs an approval.
  final List<OutgoingApprovalReason> reasons;

  /// The contract of the event.
  static const contract = Contract<RefundApprovalRequested>(
    name: 'RefundApprovalRequested',
    schema: ObjectRule(_read),
    toData: _toData,
  );

  static Checked<RefundApprovalRequested> _read(ObjectReader f) {
    final refundId = f.required('refundId', _refundId);
    final shopId = f.required('shopId', RefundRules.shopId);
    final orderId = f.required('orderId', RefundRules.orderId);
    final reasons = f.required('reasons', const Many(Choice(OutgoingApprovalReason.values), minItems: 1, unique: true));
    return f.build(
      () => RefundApprovalRequested(refundId: refundId(), shopId: shopId(), orderId: orderId(), reasons: reasons()),
    );
  }

  static Object? _toData(RefundApprovalRequested e) => {
    'refundId': e.refundId,
    'shopId': e.shopId,
    'orderId': e.orderId,
    'reasons': [for (final reason in e.reasons) reason.name],
  };

  @override
  String toString() => 'RefundApprovalRequested($refundId, $orderId)';
}
