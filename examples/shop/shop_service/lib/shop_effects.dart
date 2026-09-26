/// The effects of the shop service.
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
]);
