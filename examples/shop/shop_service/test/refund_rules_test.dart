/// Tests the pure rules of a refund, `RefundPlanner` and `RefundApprovalPolicy`, with no app.
library;

import 'package:cadence_contract/cadence_contract.dart';
import 'package:shop_contracts/shop_contracts.dart';
import 'package:shop_service/shop_service.dart';
import 'package:test/test.dart';

/// The payment time of the order.
final paidAt = DateTime.utc(2026, 11, 1);

/// The time of each plan: 37 days after the payment.
final now = DateTime.utc(2026, 12, 8);

/// An order of two lines: three mugs of 50.00 AUD, and one lamp of 20.00 AUD that is refunded.
Order anOrder({
  OrderStatus status = .delivered,
  DateTime? paid,
  int refundedMinor = 0,
  bool chargeback = false,
}) => Order(
  id: 'ord_1',
  shopId: 'shp_1',
  placedBy: 'usr_customer',
  status: status,
  paidAt: paid ?? paidAt,
  currency: 'AUD',
  version: 4,
  refundedMinor: refundedMinor,
  hasOpenChargeback: chargeback,
  lines: const [
    OrderLine(id: 'lin_1', quantity: 3, unitPrice: Money.minor(5000, 'AUD')),
    OrderLine(id: 'lin_2', quantity: 1, unitPrice: Money.minor(2000, 'AUD'), refundedQuantity: 1),
  ],
);

/// A refund body with the [scope], for a damaged item.
IncomingRefundBody body(RefundScope scope) => IncomingRefundBody(scope: scope, reason: .damaged);

/// The code and the pointer of each issue of [checked].
List<(String, String?)> issuesOf(Checked<Object?> checked) => [
  for (final issue in checked.issuesOrNull ?? const <Issue>[]) (issue.code, issue.pointer),
];

void main() {
  group('RefundPlanner', () {
    test('a full refund includes each line that is still refundable, and the refundable total', () {
      final plan = RefundPlanner.plan(anOrder(refundedMinor: 2000), body(const FullRefund()), now: now).valueOrNull!;
      expect([for (final line in plan.lines) (line.line.id, line.quantity)], [('lin_1', 3)]);
      expect(plan.total, const Money.minor(15000, 'AUD'));
    });

    test('a refund of lines gives the amount of each line, and the sum', () {
      const scope = LinesRefund([IncomingRefundLine(lineId: 'lin_1', quantity: 2)]);
      final plan = RefundPlanner.plan(anOrder(), body(scope), now: now).valueOrNull!;
      expect(
        (plan.lines.single.amount, plan.total),
        (const Money.minor(10000, 'AUD'), const Money.minor(10000, 'AUD')),
      );
    });

    test('each bad line comes back at its pointer, in one Fail', () {
      const scope = LinesRefund([
        IncomingRefundLine(lineId: 'lin_9', quantity: 1),
        IncomingRefundLine(lineId: 'lin_1', quantity: 4),
        IncomingRefundLine(lineId: 'lin_2', quantity: 1),
        IncomingRefundLine(lineId: 'lin_1', quantity: 1),
      ]);
      final planned = RefundPlanner.plan(anOrder(), body(scope), now: now);
      expect(issuesOf(planned), [
        ('shop.unknown_order_line', '/body/scope/lines/0/lineId'),
        ('shop.refund_quantity_exceeded', '/body/scope/lines/1/quantity'),
        ('shop.refund_quantity_exceeded', '/body/scope/lines/2/quantity'),
      ]);
      expect(planned.issuesOrNull!.elementAt(1).params, {'refundable': 3});
      expect(planned.issuesOrNull!.elementAt(2).params, {'refundable': 0});
    });

    test('an amount must have the currency of the order, and must be refundable', () {
      Checked<RefundPlan> amount(String value, String currency) => RefundPlanner.plan(
        anOrder(refundedMinor: 2000),
        body(AmountRefund(IncomingMoney(amount: value, currency: currency))),
        now: now,
      );
      expect(amount('25.50', 'AUD').valueOrNull!.total, const Money.minor(2550, 'AUD'));
      expect(amount('25.50', 'AUD').valueOrNull!.lines, isEmpty);
      expect(issuesOf(amount('25.50', 'EUR')), [('shop.currency_mismatch', '/body/scope/amount/currency')]);
      final over = amount('150.01', 'AUD');
      expect(issuesOf(over), [('shop.refund_amount_exceeded', '/body/scope/amount/amount')]);
      expect(over.issuesOrNull!.single.params, {
        'refundable': {'amount': '150.00', 'currency': 'AUD'},
      });
    });

    test('the same line two times, or lines after an amount refund, cannot refund more than the order', () {
      const twice = LinesRefund([
        IncomingRefundLine(lineId: 'lin_1', quantity: 2),
        IncomingRefundLine(lineId: 'lin_1', quantity: 2),
      ]);
      final planned = RefundPlanner.plan(anOrder(), body(twice), now: now);
      expect(issuesOf(planned), [('shop.refund_quantity_exceeded', '/body/scope/lines/1/quantity')]);
      expect(planned.issuesOrNull!.single.params, {'refundable': 1});

      // 140.00 of the 150.00 AUD is refunded as an amount. The quantities of the lines do not change.
      const lines = LinesRefund([IncomingRefundLine(lineId: 'lin_1', quantity: 1)]);
      final afterAmount = RefundPlanner.plan(anOrder(refundedMinor: 16000), body(lines), now: now);
      expect(issuesOf(afterAmount), [('shop.refund_amount_exceeded', '/body/scope')]);
      expect(afterAmount.issuesOrNull!.single.params, {
        'refundable': {'amount': '10.00', 'currency': 'AUD'},
      });

      final none = RefundPlanner.plan(anOrder(refundedMinor: 17000), body(const FullRefund()), now: now);
      expect(issuesOf(none), [('shop.order_not_refundable', null)]);
    });

    test('the contract refuses two lines with the same id', () {
      final read = IncomingRefundBody.rule.parse({
        'scope': {
          'type': 'lines',
          'lines': [
            {'lineId': 'lin_1', 'quantity': 1},
            {'lineId': 'lin_1', 'quantity': 1},
          ],
        },
        'reason': 'damaged',
      });
      expect(read.issuesOrNull?.map((issue) => issue.code), contains('cadence.duplicate_item'));
    });

    test('an order that is not refundable, or that was paid more than 365 days ago, gives 409 for the order', () {
      final cancelled = RefundPlanner.plan(anOrder(status: .cancelled), body(const FullRefund()), now: now);
      expect(issuesOf(cancelled), [('shop.order_not_refundable', null)]);
      expect(cancelled.issuesOrNull!.single.at.source, IssueSource.resource);
      final old = RefundPlanner.plan(
        anOrder(paid: now.subtract(const Duration(days: 366))),
        body(const FullRefund()),
        now: now,
      );
      expect(issuesOf(old), [('shop.refund_window_expired', null)]);
      expect(old.issuesOrNull!.single.params['days'], 365);
    });
  });

  group('RefundApprovalPolicy', () {
    const agent = Membership(shopId: 'shp_1', role: .supportAgent);
    const supervisor = Membership(shopId: 'shp_1', role: .supportSupervisor);

    RefundPlan total(int minor) => RefundPlan(lines: const [], total: Money.minor(minor, 'AUD'));

    Set<OutgoingApprovalReason> reasons(Approval approval) => switch (approval) {
      AutoApproved() => const {},
      NeedsApproval(:final reasons) => reasons,
    };

    test('a refund to the limit, in the window and with no chargeback, needs no approval', () {
      expect(RefundApprovalPolicy.route(agent, total(10000), anOrder(), now: now), isA<AutoApproved>());
    });

    test('an agent over the limit or outside the window needs an approval; a supervisor does not', () {
      final old = anOrder(paid: now.subtract(const Duration(days: 91)));
      final approval = RefundApprovalPolicy.route(agent, total(10001), old, now: now);
      expect(reasons(approval), {OutgoingApprovalReason.overLimit, OutgoingApprovalReason.outsideWindow});
      expect((approval as NeedsApproval).requiredPermission.code, 'refunds.approve');
      expect(RefundApprovalPolicy.route(supervisor, total(10001), old, now: now), isA<AutoApproved>());
    });

    test('an override changes the limit, and an open chargeback always needs an approval', () {
      const generous = Membership(shopId: 'shp_1', role: .supportAgent, refundLimitOverride: 50000);
      expect(RefundApprovalPolicy.route(generous, total(40000), anOrder(), now: now), isA<AutoApproved>());
      expect(reasons(RefundApprovalPolicy.route(supervisor, total(100), anOrder(chargeback: true), now: now)), {
        OutgoingApprovalReason.chargebackOpen,
      });
    });
  });

  group('Membership', () {
    test('a suspended member has no permissions', () {
      const suspended = Membership(shopId: 'shp_1', role: .owner, suspended: true);
      expect(suspended.can(.refundsCreate), isFalse);
      expect(suspended.refundLimit, Membership.defaultRefundLimit);
    });

    test('a viewer cannot ask for a refund, and an owner has no refund limit', () {
      expect(const Membership(shopId: 'shp_1', role: .viewer).can(.refundsCreate), isFalse);
      expect(const Membership(shopId: 'shp_1', role: .owner).refundLimit, isNull);
    });
  });

  test('ShopIssueMessages gives each refund kind its own message', () {
    const messages = ShopIssueMessages();
    expect(messages.message(Issue(const RefundQuantityExceeded(2))), 'Only 2 of this line can be refunded');
    expect(
      messages.message(Issue(const OrderNotRefundable('cancelled'))),
      'An order that is cancelled cannot be refunded',
    );
  });
}
