/// The events of a refund.
///
/// `CreateRefundHandler` records one of these events. The engine delivers it after the commit.
library;

import 'package:cadence_contract/cadence_contract.dart';

import '../products/outgoing_money.dart';
import 'create_refund.dart' show RefundRules;
import 'outgoing_refund.dart' show OutgoingApprovalReason;

part 'refund_events.g.dart';

/// The rule of a refund id, for example `rfd_1`.
const _refundId = TextRule(
  maxLength: 44,
  pattern: r'^rfd_[A-Za-z0-9]{1,40}$',
  patternName: 'refund_id',
  examples: ['rfd_1'],
);

/// A refund was approved. The payment provider must pay it.
@OutgoingContract(name: 'RefundRequested')
final class RefundRequested {
  /// Makes the event.
  const RefundRequested({required this.refundId, required this.shopId, required this.orderId, required this.total});

  /// The id of the refund. The payment provider gets the effect id as its idempotency key.
  @Rule(_refundId)
  final String refundId;

  /// The id of the shop.
  @Rule(RefundRules.shopId)
  final String shopId;

  /// The id of the order.
  @Rule(RefundRules.orderId)
  final String orderId;

  /// The total of the refund.
  final OutgoingMoney total;

  /// The contract of the event.
  static const contract = _$RefundRequestedContract;

  @override
  String toString() => 'RefundRequested($refundId, $orderId)';
}

/// A refund waits for the approval of a supervisor. The supervisors of the shop must know.
@OutgoingContract(name: 'RefundApprovalRequested')
final class RefundApprovalRequested {
  /// Makes the event.
  const RefundApprovalRequested({
    required this.refundId,
    required this.shopId,
    required this.orderId,
    required this.reasons,
  });

  /// The id of the refund.
  @Rule(_refundId)
  final String refundId;

  /// The id of the shop.
  @Rule(RefundRules.shopId)
  final String shopId;

  /// The id of the order.
  @Rule(RefundRules.orderId)
  final String orderId;

  /// Why the refund needs an approval.
  @Rule(Many(Choice(OutgoingApprovalReason.values), minItems: 1, unique: true))
  final List<OutgoingApprovalReason> reasons;

  /// The contract of the event.
  static const contract = _$RefundApprovalRequestedContract;

  @override
  String toString() => 'RefundApprovalRequested($refundId, $orderId)';
}
