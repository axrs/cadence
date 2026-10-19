/// The effects of the shop service.
library;

import 'package:cadence/cadence.dart';

import 'app.dart';

// #docregion effects
/// A product was created.
final class ProductCreated {
  /// Makes the event for the product [productId] with the [name].
  const ProductCreated(this.productId, this.name);

  /// The id of the new product.
  final String productId;

  /// The name of the new product.
  final String name;
}

/// The effects of the app. After the commit, the feed of the catalog announces each new product.
///
/// `afterCommit` does not keep the effect. If the process stops after the commit, the message is lost. That costs
/// little for a message to the team. For an effect that must not be lost, use `EffectRoute.outbox`.
final shopEffects = EffectRegistry<ShopDeps>([
  EffectRoute.afterCommit<ProductCreated, ShopDeps>(
    handle: (event, ctx, deps) => deps.feed.announce('New product: ${event.name} (${event.productId})'),
  ),
]);
// #enddocregion effects
