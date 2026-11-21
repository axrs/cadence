/// The samples of the README of `cadence_webhooks`.
library;

import 'package:cadence/cadence.dart';
import 'package:cadence_webhooks/cadence_webhooks.dart';

/// The signing secrets of the shop, newest first.
final class ShopSecrets {
  /// Makes the secrets.
  const ShopSecrets(this.stripeWebhook);

  /// The signing secrets of the Stripe endpoint, newest first.
  final List<String> stripeWebhook;
}

/// The dependencies of the shop.
final class ShopDeps {
  /// Makes the dependencies with the [secrets].
  const ShopDeps(this.secrets);

  /// The signing secrets.
  final ShopSecrets secrets;
}

/// Makes the authenticator of Stripe, and reads one event of Stripe.
WebhookAuthenticator<ShopDeps> readStripeEvent(IncomingStripeEvent incoming, RequestContext ctx) {
  // #docregion stripe
  final stripe = WebhookAuthenticator<ShopDeps>.stripe(secrets: (deps) => deps.secrets.stripeWebhook);

  switch (incoming) {
    case PaymentIntentSucceeded(:final paymentIntent):
      ctx.note('stripe.paid', paymentIntent.id);
    case ChargeRefunded(:final charge):
      ctx.note('stripe.refunded', charge.id);
    case UnknownStripeEvent(:final type): // a type that the contract does not know: 202, ignore it
      ctx.note('webhook.ignored', type);
    case UnreadableStripeEvent(:final issues): // a known type that does not parse: 202, log an error
      ctx.note('webhook.unreadable', issues.length);
  }
  // #enddocregion stripe
  return stripe;
}
