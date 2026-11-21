/// The samples of the guide to outgoing webhooks.
library;

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_webhooks/cadence_webhooks.dart';

/// The dependencies of the sample.
final class ShippingDeps {
  /// Makes the dependencies with the [store] of the subscriptions and the attempts.
  ShippingDeps(this.store);

  /// The subscriptions and the log of the attempts. Use `PgWebhookStore` or `DynamoWebhookStore` in production.
  final InMemoryWebhookStore store;

  /// The subscriptions that the delivery job disabled.
  final disabled = <String>[];
}

// #docregion setup
/// The outgoing webhooks of the app. Add `webhooks.jobs` to the `JobRegistry` of the app.
final webhooks = OutgoingWebhooks<ShippingDeps>(
  subscriptions: (deps) => deps.store,
  deliveries: (deps) => deps.store,
  // Tell the customer that their endpoint gets no more events.
  onDisabled: (notice, deps) async {
    deps.disabled.add(notice.subscription.id);
    return const Pass(null);
  },
);
// #enddocregion setup

// #docregion record
/// `POST /orders/:orderId/ship`. The handler records the event `order.shipped`.
const shipOrder = Endpoint<String>.post(
  '/orders/:orderId/ship',
  name: 'ShipOrder',
  incoming: RequestContract(name: 'IncomingShipOrder', read: _readOrder),
  authentication: .none,
  idempotency: Idempotency.notApplicable(reason: 'a second call ships nothing'),
  responses: {204: ResponseSpec.empty()},
);

Checked<String> _readOrder(RequestReader r) {
  final id = r.path('orderId', const TextRule(minLength: 1, maxLength: 64));
  return r.build(() => id.value);
}

/// Ships the order. The webhook goes out only if the work commits.
final class ShipOrderHandler extends ActionHandler<String> {
  /// Makes the handler that records the events of [webhooks].
  const ShipOrderHandler(this.webhooks);

  /// The outgoing webhooks of the app.
  final OutgoingWebhooks<ShippingDeps> webhooks;

  @override
  Future<Reply> handle(String orderId, RequestContext ctx) async {
    ctx.effects.webhook(webhooks, 'order.shipped', {'orderId': orderId});
    return const Reply.noContent();
  }
}
// #enddocregion record

// #docregion app
/// The routes of the app.
final shippingRoutes = [Route<String, ShippingDeps>.of(shipOrder, (_) => ShipOrderHandler(webhooks))];

/// The jobs of the app: the fan-out job and the delivery job of the webhooks, and the other jobs of the app.
final shippingJobs = JobRegistry<ShippingDeps>([...webhooks.jobs]);
// #enddocregion app

// #docregion receive
/// The endpoint of a customer that gets the webhooks. The preset verifies the headers of Standard Webhooks.
StandardWebhookAuthenticator<List<String>> receiver({Clock clock = const Clock.system()}) =>
    StandardWebhookAuthenticator<List<String>>(
      provider: 'shop',
      clock: clock,
      // The secrets of the subscription, from the dependencies. Give two during a rotation.
      secrets: (secrets) => secrets,
    );
// #enddocregion receive
