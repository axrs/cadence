# Incoming webhooks

Take events from a provider such as Stripe: verify the signature, refuse old deliveries, process each event one
time, return `202` at once, and do the work later in a job.

For a complete service that you can run, see the recipe [A webhook that starts a job](../cookbook/webhook-to-job.md).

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
  incoming: RequestContract(name: 'IncomingStripeWebhook', read: _readWebhook, body: .required),
  authentication: .required,
  access: Access(credentials: {.webhook}),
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

The authenticator ignores a secret with fewer than 16 bytes (`WebhookAuthenticator.minSecretBytes`). The HMAC of an
empty secret is known to all persons, so a caller could sign a webhook with it. If no secret is left, each webhook
gets `503`. Treat an empty variable of the environment as no secret.

## Providers

| Authenticator | Headers | Signed payload | Tolerance |
|---|---|---|---|
| `WebhookAuthenticator.stripe` | `Stripe-Signature: t=…,v1=…` | `"$t.$body"`, HMAC-SHA256 | 300 seconds |
| `WebhookAuthenticator.standard(provider:)` | `webhook-id`, `webhook-timestamp`, `webhook-signature: v1,…` | `"$id.$timestamp.$body"`, HMAC-SHA256 with the base64 key of `whsec_…` | 300 seconds |
| `WebhookAuthenticator.hmac(...)` | Your choice | A `ReadSignature` function of the request and the raw body | Your choice |

Use `WebhookAuthenticator.hmac` for a provider with no preset. Its `signature` function reads the signature, the
signed bytes, the time and the delivery id from the request.

## Options

| Option | Default | What it does |
|---|---|---|
| `secrets` | Required | The signing secrets, newest first. A secret with fewer than 16 bytes is ignored |
| `tolerance` | 300 seconds for Stripe and Standard Webhooks | The largest difference between the signed time and the clock, in each direction |
| `replay` | None | A `ReplayWindow`: the authenticator refuses a copy of a delivery that it accepted in the window |
| `maxBodyBytes` | 512 KiB | The largest body that the authenticator reads |
| `StripeWebhookAuthenticator.idempotency` | — | The key is the `id` of the body, and the engine keeps each answer for 7 days. Stripe retries for 3 days |
| `StandardWebhookAuthenticator.idempotency` | — | The key is the `webhook-id` header, and the engine keeps each answer for 7 days |

## Copies of a delivery

A person who gets a copy of a delivery, for example from a log or a proxy, can send it again. Its signature is
correct. Three things stop it:

| Protection | What it refuses | Use it when |
|---|---|---|
| `tolerance` | A delivery signed longer ago than the tolerance | The provider signs a time. Stripe does, with 300 seconds |
| `replay: ReplayWindow(duration)` | A copy of the same signed bytes in the window | Always with a tolerance, with a `duration` the same or longer. Then no copy passes |
| Idempotency on the delivery id | Nothing: a copy gets the stored answer, and the handler does not run again | The provider has a delivery id. Stripe has the event id |

> **Warning:** `WebhookAuthenticator.hmac` has no tolerance and no window by default. With neither, a copy of a
> delivery authenticates at any time. Give a `tolerance` if the provider signs a time. If it signs no time, give a
> `replay` window and idempotency on the delivery id.

<!-- sample: ../samples/lib/guides/webhooks.dart#replay -->
```dart
/// Reads the header `x-acme-signature: t=<seconds>,v1=<hex>`. The signed payload is `"$t.$body"`.
WebhookSignature? readAcmeSignature(RawRequest request, Uint8List body) {
  final parts = {
    for (final part in request.header('x-acme-signature')!.split(','))
      if (part.split('=') case [final key, final value]) key.trim(): value.trim(),
  };
  final t = int.tryParse(parts['t'] ?? '');
  final v1 = hexBytes(parts['v1'] ?? '');
  // A `DateTime` holds at most 8,640,000,000,000 seconds from the epoch. A larger `t` is not a time.
  if (t == null || t < 0 || t > 8640000000000 || v1.isEmpty) return null;
  return WebhookSignature(
    payload: [...utf8.encode('$t.'), ...body],
    signatures: [v1],
    signedAt: DateTime.fromMillisecondsSinceEpoch(t * 1000, isUtc: true),
  );
}

/// The authenticator of Acme. The tolerance refuses an old copy, and the window refuses a new copy.
final acmeAuthenticator = WebhookAuthenticator<PaymentDeps>.hmac(
  provider: 'acme',
  scheme: 'x-acme-signature',
  secrets: (deps) => deps.secrets,
  signature: readAcmeSignature,
  tolerance: const Duration(minutes: 5),
  replay: ReplayWindow(const Duration(minutes: 5)),
);
```

A copy in the window gets `401` with the reason `replay` in the logs. The window keeps the SHA-256 of each signed
payload, not the body, and records only a delivery with a correct signature. If the scheme signs a time, the window
also keeps the payload until the tolerance of that time ends, plus one second. Thus a provider clock that is ahead of
the server clock does not open a gap between the window and the tolerance.

A provider that sends a retry with the same signed bytes also gets the `401`. Stripe signs each retry again with a
new time, so its retries pass. For another provider, make the window shorter than its first retry, or use only
idempotency.

The default log, `InMemoryDeliveryLog`, is in the memory of one process. If the app runs in more than one process,
give `ReplayWindow(duration, log: ...)` a `DeliveryLog` that the processes share. Its `record` must examine and
record the key in one atomic step, for example `SET key 1 NX PX <ms>` in Redis.

## Events in the wrong order

A provider does not send its events in order: `charge.refunded` can come before `charge.succeeded`. Make the
changes of a job conditional:

- Compare the time of the event with the stored time, and ignore an older event.
- Or use the event only as a signal, and read the current state from the API of the provider.

## Issues and statuses

| Case | Status | Why |
|---|---|---|
| No signature, a wrong signature, a changed body or an old time | 401 | Nobody can post fake events |
| A copy of a delivery in the `replay` window | 401 | Nobody can send a captured delivery again |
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
- `cadence webhook send standard order.paid --data '{"id":"ord_1"}' --secret whsec_…`. It sends the payload
  `{type, timestamp, data}`, signed as Standard Webhooks, to `/webhooks/standard`.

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
      deps: PaymentDeps(['whsec_new_signing_key', 'whsec_test_signing_key']),
      jobs: Jobs(registry: JobRegistry([processStripeEvent])),
      clock: clock,
    );
  });

  test('a signed event records one job and gets 202; the job marks the order as paid', () async {
    final stripe = MkWebhook.stripe(secret: 'whsec_test_signing_key', clock: clock);
    final res = await app.send(stripe.sign(StripeSamples.paymentIntentSucceeded(orderId: 'ord_1')));
    expect(res, hasStatus(202));
    await app.jobs.runDue();
    expect(app.deps.paid, ['ord_1']);
  });

  test('the whole convention, with the old secret of a rotation', () async {
    await expectWebhookConvention(
      app,
      stripeWebhook,
      signer: MkWebhook.stripe(secret: 'whsec_new_signing_key', clock: clock),
      sample: StripeSamples.paymentIntentSucceeded(),
      rotatedSecret: 'whsec_test_signing_key',
    );
  });
}
```

## Limits

- Stripe and Standard Webhooks have a preset. `MkWebhook.standard` signs a test delivery as Standard Webhooks, and
  `StandardWebhookSigner` signs the webhooks that an app sends: see [Outgoing webhooks](outgoing-webhooks.md). The
  presets of GitHub and Shopify, and signatures with a public key, are not built.
- The Stripe contract knows `payment_intent.succeeded` and `charge.refunded`. Each other type is an
  `UnknownStripeEvent`.
