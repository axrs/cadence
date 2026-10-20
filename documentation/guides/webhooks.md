# Incoming webhooks

Take events from a provider such as Stripe: verify the signature, refuse old deliveries, process each event one
time, return `202` at once, and do the work later in a job. This page describes cadence 0.1, a pre-release.

## When to use it

Use it for each route that a provider calls. The convention has five rules:

1. Verify the signature as authentication, before the body is parsed.
2. Refuse a stale delivery, so that nobody can send a captured request again later.
3. Deduplicate on the event id of the provider. A second delivery gets the stored answer.
4. Record a job and return `202`. The job does the work, with retries.
5. Parse leniently. An unknown field or an unknown event type never gives a 4xx.

A 4xx or a slow answer makes the provider send the event again. After many failures, the provider can turn off
the endpoint.

## Setup

Add `cadence_webhooks`. The endpoint takes the lenient Stripe contract, uses the event id as the idempotency key,
and accepts only the credential of a webhook:

<!-- sample: ../samples/lib/guides/webhooks.dart#endpoint -->
```dart
/// `POST /webhooks/stripe`. Only a delivery with the signature of Stripe passes. The id of the event is the
/// idempotency key, so a second delivery gets the stored `202`.
const stripeWebhook = Endpoint<IncomingStripeEvent>.post(
  '/webhooks/stripe',
  name: 'StripeWebhook',
  incoming: RequestContract(name: 'IncomingStripeWebhook', read: _readWebhook, body: BodyRule.required),
  authentication: Authentication.required,
  access: Access(credentials: {CredentialKind.webhook}),
  idempotency: StripeWebhookAuthenticator.idempotency,
  rateLimits: [RateLimit.exempt(reason: 'signed by Stripe, which limits its own retries')],
  maxBodyBytes: 512 * 1024,
  responses: {202: ResponseSpec.empty()},
);
```

The handler records a job for each known event and notes the others. It returns `202` with no body:

<!-- sample: ../samples/lib/guides/webhooks.dart#handler -->
```dart
/// Records a job for each known event, and returns `202` at once. The job does the work later.
final class StripeWebhookHandler extends ActionHandler<IncomingStripeEvent> {
  /// Makes the handler.
  const StripeWebhookHandler();

  @override
  Future<Reply> handle(IncomingStripeEvent incoming, RequestContext ctx) async {
    switch (incoming) {
      case UnknownStripeEvent(:final type):
        ctx.note('webhook.ignored', type);
      case UnreadableStripeEvent(:final type):
        ctx.note('webhook.unreadable', type);
      case final event:
        ctx.effects.enqueue(processStripeEvent, event);
    }
    return Reply.accepted();
  }
}

/// The job that does the work of an event, with the retries of the job runner.
const processStripeEvent = Job<IncomingStripeEvent, PaymentDeps>(
  name: 'ProcessStripeEvent',
  incoming: IncomingStripeEvent.contract,
  create: ProcessStripeEventHandler.new,
);

/// Marks the order of a successful payment as paid.
final class ProcessStripeEventHandler extends JobHandler<IncomingStripeEvent> {
  /// Makes the handler.
  ProcessStripeEventHandler(this.deps);

  /// The dependencies of the job.
  final PaymentDeps deps;

  @override
  Future<Checked<JobOutcome>> run(IncomingStripeEvent event, JobContext ctx) async {
    if (event case PaymentIntentSucceeded(:final paymentIntent)) {
      deps.paid.add(paymentIntent.metadata['orderId'] ?? '');
      return const Pass(JobOutcome.done());
    }
    return const Pass(JobOutcome.done(note: 'not handled'));
  }
}
```

Give the route its own authenticator:

<!-- sample: ../samples/lib/guides/webhooks.dart#route -->
```dart
/// The route of the webhook, with its own authenticator. A user token does not authenticate it.
Route<Object?, PaymentDeps> stripeRoute({Clock clock = const Clock.system()}) => Route.of(
  stripeWebhook,
  (_) => const StripeWebhookHandler(),
  authenticator: WebhookAuthenticator<PaymentDeps>.stripe(secrets: (deps) => deps.secrets, clock: clock),
);
```

The secrets come from the dependencies, newest first. To change a secret with no downtime, add the new secret,
change the secret at the provider, then remove the old secret.

## Providers

| Authenticator | Headers | Signed payload | Tolerance |
|---|---|---|---|
| `WebhookAuthenticator.stripe` | `Stripe-Signature: t=…,v1=…` | `"$t.$body"`, HMAC-SHA256 | 300 seconds |
| `WebhookAuthenticator.hmac(...)` | Your choice | A `ReadSignature` function of the request and the raw body | Your choice |

Use `WebhookAuthenticator.hmac` for a provider with no preset. Its `signature` function reads the signature, the
signed bytes, the time and the delivery id from the request.

## Options

| Option | Default | What it does |
|---|---|---|
| `secrets` | Required | The signing secrets, newest first |
| `tolerance` | 300 seconds for Stripe | The largest difference between the signed time and the clock, in each direction |
| `maxBodyBytes` | 512 KiB | The largest body that the authenticator reads |
| `StripeWebhookAuthenticator.idempotency` | — | The key is the `id` of the body, and the engine keeps each answer for 7 days. Stripe retries for 3 days |

## Events in the wrong order

A provider does not send its events in order: `charge.refunded` can come before `charge.succeeded`. Make the
changes of a job conditional:

- Compare the time of the event with the stored time, and ignore an older event.
- Or use the event only as a signal, and read the current state from the API of the provider.

## Issues and statuses

| Case | Status | Why |
|---|---|---|
| No signature, a wrong signature, a changed body or an old time | 401 | Nobody can post fake events |
| A user token on the webhook route | 401 | A user token does not authenticate a webhook |
| The same event again | 202, with `Idempotent-Replayed: true` | The job is not recorded again |
| An unknown field or an unknown event type | 202 | A 4xx makes the provider retry |
| A known type that does not parse | 202, an `UnreadableStripeEvent` | The handler writes a note. Look at it, and correct the contract |
| A body that is not JSON | 400 | The provider retries, and your metrics show it |

## Local development

A provider cannot send to `localhost`. Use one of these:

- The forwarder of the provider, for example `stripe listen --forward-to localhost:8080/webhooks/stripe`. Put its
  test secret in the secrets of the development root.
- `cadence webhook send stripe payment_intent.succeeded`. It signs an example event with `--secret` or
  `CADENCE_WEBHOOK_SECRET`, and sends it to `/webhooks/stripe`.

`cadence add webhook stripe` writes a webhook endpoint and its test into your app.

## Tests

`MkWebhook.stripe` signs a delivery as Stripe does. `expectWebhookConvention` sends ten deliveries and checks each
rule of the convention: no signature, a wrong secret, a changed body, an old time, a correct event, the same event
again, an unknown type, an unknown field, a user token, and the rotated secret:

<!-- sample: ../samples/test/webhooks_test.dart#test -->
```dart
void main() {
  late MkClock clock;
  late MkApp<PaymentDeps> app;

  setUp(() {
    clock = MkClock(DateTime.utc(2026, 12, 9, 12));
    app = MkApp(
      routes: [stripeRoute(clock: clock)],
      dependencies: PaymentDeps(['whsec_new', 'whsec_test']),
      jobs: JobRegistry([processStripeEvent]),
      clock: clock,
    );
  });

  test('a signed event records one job and gets 202; the job marks the order as paid', () async {
    final stripe = MkWebhook.stripe(secret: 'whsec_test', clock: clock);
    final res = await app.send(stripe.sign(StripeSamples.paymentIntentSucceeded(orderId: 'ord_1')));
    expect(res, hasStatus(202));
    await app.jobs.runDue();
    expect(app.dependencies.paid, ['ord_1']);
  });

  test('the whole convention, with the old secret of a rotation', () async {
    await expectWebhookConvention(
      app,
      stripeWebhook,
      signer: MkWebhook.stripe(secret: 'whsec_new', clock: clock),
      sample: StripeSamples.paymentIntentSucceeded(),
      rotatedSecret: 'whsec_test',
    );
  });
}
```

## Limits

- Only Stripe has a preset. The presets of GitHub, Shopify and Standard Webhooks, and signatures with a public key,
  are planned.
- The Stripe contract knows `payment_intent.succeeded` and `charge.refunded`. Each other type is an
  `UnknownStripeEvent`.

