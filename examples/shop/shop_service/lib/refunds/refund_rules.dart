/// The pure rules of a refund: what it includes, and whether it needs an approval.
///
/// The rules use no I/O. `CreateRefundHandler` calls them, and `refund_rules_test.dart` tests them with no app.
library;

import 'package:cadence_contract/cadence_contract.dart';
import 'package:shop_contracts/shop_contracts.dart';

import '../products/product.dart' show Money;
import 'membership.dart';
import 'order.dart';

/// A line of a planned refund.
final class RefundLinePlan {
  /// Makes the line.
  const RefundLinePlan(this.line, this.quantity);

  /// The line of the order.
  final OrderLine line;

  /// The quantity to refund.
  final int quantity;

  /// The amount of the line in the refund.
  Money get amount => line.amountOf(quantity);
}

/// What a refund includes: the lines and the total.
final class RefundPlan {
  /// Makes the plan.
  const RefundPlan({required this.lines, required this.total});

  /// Makes the plan of the [lines]. The total is the sum of their amounts, in the [currency].
  factory RefundPlan.ofLines(List<RefundLinePlan> lines, String currency) => RefundPlan(
    lines: lines,
    total: Money.minor(lines.fold(0, (total, line) => total + line.amount.minor), currency),
  );

  /// The lines. A refund of a fixed amount has no lines.
  final List<RefundLinePlan> lines;

  /// The total of the refund.
  final Money total;
}

/// Decides what a refund includes. The rules do no I/O and do not throw.
abstract final class RefundPlanner {
  /// The time after the payment in which a refund is possible.
  static const hardWindow = Duration(days: 365);

  /// The pointer of an issue of the order: the resource, not the request.
  static const _order = IssuePath.from(.resource);

  /// The pointer of the scope in the body.
  static final _scope = IssuePath.body / 'scope';

  /// Plans the refund of the [body] on the [order], at the time [now].
  ///
  /// The rules are:
  ///
  /// 1. The state of the order must permit a refund (`OrderNotRefundable`).
  /// 2. The order was paid in the [hardWindow] (`RefundWindowExpired`).
  /// 3. Each line must exist (`UnknownOrderLine`), and its quantity must be refundable (`RefundQuantityExceeded`).
  ///    The rules examine each line, and give all bad lines together.
  /// 4. An amount must have the currency of the order (`CurrencyMismatch`), and must be refundable
  ///    (`RefundAmountExceeded`).
  /// 5. The total of each plan must not be more than the refundable total of the order (`RefundAmountExceeded`).
  ///    An order with no refundable total is not refundable (`OrderNotRefundable`). An amount refund does not
  ///    change the quantities, so a later refund of lines can be more than the refundable total.
  static Checked<RefundPlan> plan(Order order, IncomingRefundBody body, {required DateTime now}) {
    if (!order.status.isRefundable) {
      return Fail(Issues.single(OrderNotRefundable(order.status.name), at: _order));
    }
    if (now.difference(order.paidAt) > hardWindow) {
      return Fail(Issues.single(RefundWindowExpired(order.paidAt, hardWindow.inDays), at: _order));
    }
    final refundable = order.refundableTotal;
    if (refundable.minor <= 0) {
      return Fail(Issues.single(OrderNotRefundable(OrderStatus.refunded.name), at: _order));
    }
    final planned = switch (body.scope) {
      FullRefund() => Pass(_full(order)),
      LinesRefund(:final lines) => _lines(order, lines),
      AmountRefund(:final amount) => _amount(order, amount),
    };
    return planned.andThen((plan) {
      if (plan.total.minor <= refundable.minor) return Pass(plan);
      final limit = IncomingMoney(amount: refundable.toDecimalString(), currency: refundable.currency);
      return Fail(Issues.single(RefundAmountExceeded(limit), at: _scope));
    });
  }

  /// Plans a refund of each quantity that is still refundable.
  static RefundPlan _full(Order order) => RefundPlan(
    lines: [
      for (final line in order.lines)
        if (line.refundableQuantity > 0) RefundLinePlan(line, line.refundableQuantity),
    ],
    total: order.refundableTotal,
  );

  /// Plans a refund of the [lines]. Gives an issue for each bad line, all together.
  static Checked<RefundPlan> _lines(Order order, List<IncomingRefundLine> lines) {
    final planned = <RefundLinePlan>[];
    final issues = <Issue>[];
    // The contract refuses two lines with the same id. The rules also add the quantities of each id, so that a
    // caller of the rules with no contract cannot refund a line two times.
    final used = <String, int>{};
    for (final (i, line) in lines.indexed) {
      final at = _scope / 'lines' / i;
      final before = used[line.lineId] ?? 0;
      switch (order.lineById(line.lineId)) {
        case null:
          issues.add(Issue(UnknownOrderLine(line.lineId), at: at / 'lineId'));
        case final found when before + line.quantity > found.refundableQuantity:
          issues.add(Issue(RefundQuantityExceeded(found.refundableQuantity - before), at: at / 'quantity'));
        case final found:
          used[line.lineId] = before + line.quantity;
          planned.add(RefundLinePlan(found, line.quantity));
      }
    }
    if (Issues.tryOf(issues) case final found?) return Fail(found);
    return Pass(RefundPlan.ofLines(planned, order.currency));
  }

  /// Plans a refund of a fixed [amount] in the currency of the order.
  static Checked<RefundPlan> _amount(Order order, IncomingMoney amount) {
    final at = _scope / 'amount';
    if (amount.currency != order.currency) {
      return Fail(Issues.single(CurrencyMismatch(order.currency), at: at / 'currency'));
    }
    final asked = Money.decimal(amount.amount, amount.currency);
    final refundable = order.refundableTotal;
    if (asked.minor > refundable.minor) {
      final limit = IncomingMoney(amount: refundable.toDecimalString(), currency: refundable.currency);
      return Fail(Issues.single(RefundAmountExceeded(limit), at: at / 'amount'));
    }
    return Pass(RefundPlan(lines: const [], total: asked));
  }
}

/// The decision of the [RefundApprovalPolicy].
sealed class Approval {
  /// Makes the decision. Only the variants of this file call it.
  const Approval();
}

/// The refund needs no approval. It is processed at once.
final class AutoApproved extends Approval {
  /// Makes the decision.
  const AutoApproved();
}

/// The refund waits for a supervisor with [requiredPermission].
final class NeedsApproval extends Approval {
  /// Makes the decision for the [reasons], one or more.
  const NeedsApproval(this.reasons);

  /// Why the refund needs an approval.
  final Set<OutgoingApprovalReason> reasons;

  /// The permission that approves the refund.
  ShopPermission get requiredPermission => .refundsApprove;
}

/// Decides whether a refund needs an approval. A business rule never refuses the refund: it sends the refund to a
/// supervisor.
abstract final class RefundApprovalPolicy {
  /// After this time, a refund needs the permission `refunds.outside_window`, or an approval.
  static const softWindow = Duration(days: 90);

  /// Decides for the [plan] of the [member] on the [order], at the time [now].
  ///
  /// The reasons are:
  ///
  /// - The total is more than the refund limit of the member.
  /// - The order was paid before the [softWindow], and the member cannot refund it alone.
  /// - The order has an open chargeback. No permission removes this reason.
  static Approval route(Membership member, RefundPlan plan, Order order, {required DateTime now}) {
    final reasons = {
      if (member.refundLimit case final limit? when plan.total.minor > limit) OutgoingApprovalReason.overLimit,
      if (now.difference(order.paidAt) > softWindow && !member.can(.refundsOutsideWindow))
        OutgoingApprovalReason.outsideWindow,
      if (order.hasOpenChargeback) OutgoingApprovalReason.chargebackOpen,
    };
    return reasons.isEmpty ? const AutoApproved() : NeedsApproval(reasons);
  }
}
