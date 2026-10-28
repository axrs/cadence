/// The internal model of a refund, and its responses and events.
///
/// `CreateRefundHandler` gives a `RefundDraft` to the `OrderStore`, and gets a `Refund` back. The functions of this
/// file change a refund into its response and its events.
library;

import 'package:shop_contracts/shop_contracts.dart';

import '../products/product.dart' show Money;
import 'order.dart';
import 'refund_rules.dart';

/// A refund that the store keeps.
final class Refund {
  /// Makes the refund.
  const Refund({
    required this.id,
    required this.shopId,
    required this.orderId,
    required this.lines,
    required this.total,
    required this.reason,
    required this.restock,
    required this.requestedBy,
    required this.approvalReasons,
    required this.createdAt,
    this.note,
  });

  /// The id of the refund, for example `rfd_1`.
  final String id;

  /// The id of the shop.
  final String shopId;

  /// The id of the order.
  final String orderId;

  /// The lines, as the id of the line, the quantity and the amount.
  final List<(String, int, Money)> lines;

  /// The total of the refund.
  final Money total;

  /// Why the staff member asked for the refund.
  final RefundReason reason;

  /// A note for people, or `null`.
  final String? note;

  /// Whether the goods go back into the stock.
  final bool restock;

  /// The id of the staff member who asked for the refund.
  final String requestedBy;

  /// Why the refund waits for an approval. If the set is empty, the refund is approved.
  final Set<OutgoingApprovalReason> approvalReasons;

  /// The time when the refund was made.
  final DateTime createdAt;

  /// Whether the refund waits for an approval.
  bool get pendingApproval => approvalReasons.isNotEmpty;
}

/// A refund that the handler gives to the store.
final class RefundDraft {
  /// Makes the draft.
  const RefundDraft({
    required this.order,
    required this.plan,
    required this.approval,
    required this.reason,
    required this.restock,
    required this.requestedBy,
    required this.at,
    this.note,
  });

  /// The order, as the handler loaded it. The store writes only if the order still has this version.
  final Order order;

  /// What the refund includes.
  final RefundPlan plan;

  /// Whether the refund needs an approval.
  final Approval approval;

  /// Why the staff member asked for the refund.
  final RefundReason reason;

  /// A note for people, or `null`.
  final String? note;

  /// Whether the goods go back into the stock.
  final bool restock;

  /// The id of the staff member who asked for the refund.
  final String requestedBy;

  /// The time of the request.
  final DateTime at;

  /// Makes the refund with the [id].
  Refund toRefund(String id) => Refund(
    id: id,
    shopId: order.shopId,
    orderId: order.id,
    lines: [for (final line in plan.lines) (line.line.id, line.quantity, line.amount)],
    total: plan.total,
    reason: reason,
    note: note,
    restock: restock,
    requestedBy: requestedBy,
    approvalReasons: switch (approval) {
      AutoApproved() => const {},
      NeedsApproval(:final reasons) => reasons,
    },
    createdAt: at,
  );
}

/// Gives the public form of an amount of [money].
OutgoingMoney _money(Money money) => OutgoingMoney(amount: money.toDecimalString(), currency: money.currency);

/// Gives the response of the [refund].
OutgoingRefund toOutgoingRefund(Refund refund) => OutgoingRefund(
  id: refund.id,
  orderId: refund.orderId,
  status: refund.pendingApproval ? .pendingApproval : .processing,
  total: _money(refund.total),
  lines: [
    for (final (lineId, quantity, amount) in refund.lines)
      OutgoingRefundLine(lineId: lineId, quantity: quantity, amount: _money(amount)),
  ],
  reason: refund.reason,
  restock: refund.restock,
  requestedBy: refund.requestedBy,
  approval: refund.pendingApproval
      ? OutgoingApproval(
          reasons: [
            // A `for` statement gives no context type, so a dot shorthand is not valid here.
            // ignore: prefer-shorthands-with-enums
            for (final reason in OutgoingApprovalReason.values)
              if (refund.approvalReasons.contains(reason)) reason,
          ],
          requiredPermission: 'refunds.approve',
        )
      : null,
  createdAt: refund.createdAt,
);

/// Gives the event of an approved [refund].
RefundRequested toRefundRequested(Refund refund) =>
    RefundRequested(refundId: refund.id, shopId: refund.shopId, orderId: refund.orderId, total: _money(refund.total));

/// Gives the event of a [refund] that waits for an approval.
RefundApprovalRequested toRefundApprovalRequested(Refund refund) => RefundApprovalRequested(
  refundId: refund.id,
  shopId: refund.shopId,
  orderId: refund.orderId,
  reasons: toOutgoingRefund(refund).approval!.reasons,
);
