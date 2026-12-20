# cadence_webhooks

Webhooks for cadence: signed requests from the server of another company, and signed events to the servers of your
customers.

## What it does

- **`WebhookAuthenticator`.** Checks the signature and the time of a request before the handler runs. A
  correct request has the identity `webhook:<provider>`.
- **More than one secret.** A list of secrets lets you change the secret with no lost event.
- **Stripe.** `WebhookAuthenticator.stripe` and the contract `IncomingStripeEvent`, with an event for each type
  that the contract knows, and one for each other type.
- **Standard Webhooks.** `WebhookAuthenticator.standard` verifies a sender that signs as Standard Webhooks, and
  `StandardWebhookSigner` signs the webhooks that an app sends.
- **Outgoing webhooks.** `OutgoingWebhooks` sends the events of the app to the subscriptions of its customers, with
  retries. See [Outgoing webhooks](../../documentation/guides/outgoing-webhooks.md).
- **Tests.** `MkWebhook` of `package:cadence_test/webhooks.dart` signs a request, `StripeSamples` gives events,
  and `expectWebhookConvention` checks the whole convention.

## Install

Add the package to the dependencies of the service:

```yaml
dependencies:
  cadence_webhooks: ^1.0.0
```

The package is not on pub.dev yet. Until then, `pubspec_overrides.yaml` gives the path of a checkout: see
[Add a package of cadence](../../documentation/getting-started/installation.md#add-a-package-of-cadence). After that,
`dart pub add cadence_webhooks` adds it.

## Example

Give the authenticator to the route of the webhook:

<!-- sample: ../../documentation/samples/lib/guides/webhooks.dart#route -->
```dart
/// The route of the webhook, with its own authenticator. A user token does not authenticate it.
Route<Object?, PaymentDeps> stripeRoute({Clock clock = const Clock.system()}) => Route.of(
  stripeWebhook,
  (_) => const StripeWebhookHandler(),
  authenticator: WebhookAuthenticator<PaymentDeps>.stripe(secrets: (deps) => deps.secrets, clock: clock),
);
```

[example/README.md](example/README.md) has one more example. 

## The outcomes

| Request | Outcome |
|---|---|
| No signature header | `Refused(AuthenticationRequired(scheme: ...))`, 401 |
| A body larger than `maxBodyBytes` | `Refused(PayloadTooLarge)`, 413 |
| A signed time out of the tolerance | `Refused(AuthenticationInvalid('timestamp'))`, 401 |
| No secret gives the signature | `Refused(AuthenticationInvalid('signature'))`, 401 |
| A correct signature | `Authenticated(Identity(subject: 'webhook:<provider>', kind: CredentialKind.webhook))` |

## Stripe

<!-- sample: ../../documentation/samples/lib/packages/cadence_webhooks.dart#stripe -->
```dart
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
```

## Tests

Import the test helpers from `package:cadence_test/webhooks.dart`. Add `cadence_test` to the `dev_dependencies`.

<!-- sample: ../../documentation/samples/test/packages/cadence_webhooks_test.dart#tests -->
```dart
final stripe = MkWebhook.stripe(secret: 'whsec_test_signing_key', clock: clock);

test('a signed event gets 202', () async {
  final res = await app.send(stripe.sign(StripeSamples.paymentIntentSucceeded(orderId: 'ord_1')));
  expect(res, hasStatus(202));
});

test(
  'the whole convention',
  () => expectWebhookConvention(
    app,
    stripeWebhook,
    signer: stripe,
    sample: StripeSamples.paymentIntentSucceeded(),
    rotatedSecret: 'whsec_new_signing_key',
  ),
);
```

## Its place in the packages

- It depends on `cadence`, `cadence_contract` and `crypto`. The test helpers use `cadence_test` and `matcher`.
- `cadence webhook send` of `cadence_cli` sends a signed sample to a server on a local machine.

`dart run tool/check_imports.dart` checks the rules of the packages. See
[Packages](../../documentation/reference/packages.md).

## Documentation

- [Webhooks](../../documentation/guides/webhooks.md)
- [A webhook that starts a job](../../documentation/cookbook/webhook-to-job.md)
