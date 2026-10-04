# cadence_webhooks

Incoming webhooks for cadence: signed requests from another company's server.

Status: **pre-release**.

```dart
final github = WebhookAuthenticator<ShopDeps>.hmac(
  provider: 'github',
  scheme: 'x-hub-signature-256',
  secrets: (deps) => deps.secrets.githubWebhook,
  signature: (request, body) => switch (request.header('x-hub-signature-256')) {
    final String value when value.startsWith('sha256=') =>
      WebhookSignature(payload: body, signatures: [hexBytes(value.substring(7))]),
    _ => null,
  },
);

Route.of(githubWebhook, (_) => const GitHubWebhookHandler(), authenticator: github);
```

| Request | Outcome |
|---|---|
| No signature header | `Refused(AuthenticationRequired(scheme: ...))`, 401 |
| A body larger than `maxBodyBytes` | `Refused(PayloadTooLarge)`, 413 |
| A signed time out of the tolerance | `Refused(AuthenticationInvalid('timestamp'))`, 401 |
| No secret gives the signature | `Refused(AuthenticationInvalid('signature'))`, 401 |
| A correct signature | `Authenticated(Identity(subject: 'webhook:<provider>', kind: CredentialKind.webhook))` |

## Stripe

```dart
final stripe = WebhookAuthenticator<ShopDeps>.stripe(secrets: (deps) => deps.secrets.stripeWebhook);

switch (incoming.body) {                          // an IncomingStripeEvent
  case PaymentIntentSucceeded(:final paymentIntent): ...
  case ChargeRefunded(:final charge): ...
  case UnknownStripeEvent(:final type): ...       // a type that the contract does not know: 202, ignore it
  case UnreadableStripeEvent(:final issues): ...  // a known type that does not parse: 202, log an error
}
```

## Tests

```dart
import 'package:cadence_webhooks/testing.dart';

final stripe = MkWebhook.stripe(secret: 'whsec_test', clock: clock);
final res = await app.send(stripe.sign(StripeSamples.paymentIntentSucceeded(orderId: 'ord_1')));

test('the whole convention', () => expectWebhookConvention(
  app,
  stripeWebhook,
  signer: stripe,
  sample: StripeSamples.paymentIntentSucceeded(),
  rotatedSecret: 'whsec_new',
));
```
