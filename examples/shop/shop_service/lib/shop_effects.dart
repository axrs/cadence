/// The effects of the shop service.
///
/// A handler records an event with `ctx.effects.record`. This registry tells the engine how to deliver each type
/// of event.
library;

import 'package:cadence/cadence.dart';
import 'package:shop_contracts/shop_contracts.dart';

import 'shop_deps.dart';

/// How the shop delivers each effect that a handler records.
///
/// `ProductCreated` goes through the outbox. The engine adds it in the transaction of the request, and publishes it
/// after the response. If that fails, the relay publishes it later. The effect id is the id of the event, so a
/// consumer can find a repeated event. The events of one product go out in sequence.
final shopEffects = EffectRegistry<ShopDeps>([
  EffectRoute.outbox<ProductCreated, ShopDeps>(
    ProductCreated.contract,
    handle: (event, ctx, deps) =>
        deps.events.publish('product.created', ProductCreated.contract.toData(event), id: ctx.effectId),
    eager: true,
    orderingKey: (event) => event.productId,
  ),
  // The relay delivers the events of a refund after the commit. They are not eager: the payment provider is slow.
  EffectRoute.outbox<RefundRequested, ShopDeps>(
    RefundRequested.contract,
    handle: (event, ctx, deps) =>
        deps.events.publish('refund.requested', RefundRequested.contract.toData(event), id: ctx.effectId),
    orderingKey: (event) => event.orderId,
  ),
  EffectRoute.outbox<RefundApprovalRequested, ShopDeps>(
    RefundApprovalRequested.contract,
    handle: (event, ctx, deps) => deps.events.publish(
      'refund.approval_requested',
      RefundApprovalRequested.contract.toData(event),
      id: ctx.effectId,
    ),
    orderingKey: (event) => event.orderId,
  ),
]);
