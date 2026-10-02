/// The handler of `CreateRefund`.
library;

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:shop_contracts/shop_contracts.dart';

import '../shop_deps.dart';
import '../staff.dart';
import 'membership.dart';
import 'order.dart';
import 'order_store.dart';
import 'refund.dart';
import 'refund_rules.dart';
import 'shop_store.dart';

/// Asks for a refund of an order of a shop.
///
/// The gates run in this sequence:
///
/// 1. `ensureAuthorized`: the caller must be a member of the shop (`404`), with a membership that is not suspended
///    and the permission `refunds.create` (`403`).
/// 2. `ensurePaid`: the plan of the shop must include `refunds_api` (`402`).
/// 3. `load`: the order must be in the shop (`404`).
/// 4. `ensureAuthorizedFor`: the caller did not place the order (`403`).
/// 5. The engine compares `If-Match` with the ETag of the order (`428` or `412`).
///
/// Then `RefundPlanner` and `RefundApprovalPolicy` decide the refund, and the store keeps it. The handler records
/// `RefundRequested` for a `201`, or `RefundApprovalRequested` for a `202`. The relay delivers the event after the
/// commit. The handler does not call the payment provider.
final class CreateRefundHandler extends ResourceHandler<IncomingCreateRefund, Order> {
  /// Makes the handler.
  CreateRefundHandler(this._orders, this._shops, this._clock);

  final OrderStore _orders;
  final ShopStore _shops;
  final Clock _clock;

  /// The route of `CreateRefund`.
  static const route = Route<IncomingCreateRefund, ShopDeps>.of(createRefund, _create);

  static CreateRefundHandler _create(ShopDeps deps) => CreateRefundHandler(deps.orders, deps.shops, deps.clock);

  @override
  Checked<void> ensureAuthorized(IncomingCreateRefund incoming, RequestContext ctx) {
    final Membership member;
    switch (ctx.userAs<StaffUser>().andThen((staff) => staff.membershipIn(incoming.shopId))) {
      case Fail(:final issues):
        return Fail(issues);
      case Pass(:final value):
        member = value;
    }
    if (member.suspended) return Fail(Issues.single(const Forbidden(reason: 'membership_suspended')));
    if (!member.can(ShopPermission.refundsCreate)) {
      return Fail(Issues.single(const Forbidden(permission: 'refunds.create')));
    }
    return Checked.ok;
  }

  @override
  Future<Checked<void>> ensurePaid(IncomingCreateRefund incoming, RequestContext ctx) async =>
      switch (await _shops.findById(incoming.shopId)) {
        Fail(:final issues) => Fail(issues),
        Pass(value: null) => Fail(Issues.single(NotFound('shop', incoming.shopId))),
        Pass(value: Shop(:final features)) when features.contains('refunds_api') => Checked.ok,
        Pass(value: Shop(:final plan)) => Fail(Issues.single(PaymentRequired(feature: 'refunds_api', plan: plan))),
      };

  @override
  Future<Lookup<Order>> load(IncomingCreateRefund incoming, RequestContext ctx) async =>
      switch (await _orders.findInShop(incoming.shopId, incoming.orderId)) {
        Fail(:final issues) => Lookup.failed(issues),
        Pass(value: null) => Lookup.missing(NotFound('order', incoming.orderId)),
        Pass(value: final Order order) => Lookup.found(order),
      };

  @override
  Checked<void> ensureAuthorizedFor(IncomingCreateRefund incoming, Order resource, RequestContext ctx) =>
      ctx.userAs<StaffUser>().andThen(
        (staff) => resource.placedBy == staff.id ? Fail(Issues.single(const SelfRefundForbidden())) : Checked.ok,
      );

  @override
  String etag(Order resource) => '"${resource.id}.${resource.version}"';

  @override
  Future<Reply> handleFound(IncomingCreateRefund incoming, Order resource, RequestContext ctx) async {
    final now = _clock.now();
    final StaffUser staff;
    final Membership member;
    final RefundPlan plan;
    switch (ctx.userAs<StaffUser>().andThen((user) => user.membershipIn(resource.shopId).map((m) => (user, m)))) {
      case Fail(:final issues):
        return Reply.reject(issues);
      case Pass(value: (final user, final membership)):
        (staff, member) = (user, membership);
    }
    switch (RefundPlanner.plan(resource, incoming.body, now: now)) {
      case Fail(:final issues):
        return Reply.reject(issues);
      case Pass(:final value):
        plan = value;
    }
    final approval = RefundApprovalPolicy.route(member, plan, resource, now: now);
    ctx.note('refund.approval', approval is AutoApproved ? 'auto' : 'needed');
    final draft = RefundDraft(
      order: resource,
      plan: plan,
      approval: approval,
      reason: incoming.body.reason,
      note: incoming.body.note,
      restock: incoming.body.restock,
      requestedBy: staff.id,
      at: now,
    );
    return Reply.from(await _orders.recordRefund(draft), (refund) => _reply(refund, ctx));
  }

  static Reply _reply(Refund refund, RequestContext ctx) {
    final location = Uri.parse('/shops/${refund.shopId}/refunds/${refund.id}');
    final payload = OutgoingRefund.contract.of(toOutgoingRefund(refund));
    if (refund.pendingApproval) {
      ctx.effects.record(toRefundApprovalRequested(refund));
      return Reply.accepted(payload: payload, monitor: location);
    }
    ctx.effects.record(toRefundRequested(refund));
    return Reply.created(payload, location: location, headers: const Headers.empty().add('etag', '"${refund.id}.1"'));
  }
}
