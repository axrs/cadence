# A webhook that starts a job

Take the events of a payment provider: verify each delivery, answer at once, and do the work in a job with retries.
A second delivery of the same event does nothing. The code is in
[`examples/cookbook/webhook_to_job`](../../examples/cookbook/webhook_to_job).

## The problem

Stripe sends `payment_intent.succeeded` when a customer pays an order. Stripe waits a short time for the answer,
retries a delivery that fails, and can send the same event more than one time. An attacker can send a request that
looks like an event. The work, here to mark the order as paid, can fail, and must not occur two times.

## The solution

- `WebhookAuthenticator.stripe` verifies the signature and the time of each delivery, with each secret of a
  rotation. A user token does not authenticate the route.
- The id of the event is the idempotency key (`StripeWebhookAuthenticator.idempotency`). A second delivery gets the
  stored `202`, and the handler does not run again.
- The handler records a job as an effect and gives `202`. The engine adds the job to the outbox in the transaction
  of the request, and the relay moves it to the queue.
- The job marks the order as paid. The runner retries a failed attempt with a backoff. A second run for the same
  event changes nothing.

## The code

The endpoint, the handler and the route:

<!-- sample: ../../examples/cookbook/webhook_to_job/lib/payments.dart#endpoint -->
```dart
/// `POST /webhooks/stripe`. Only a delivery with the signature of Stripe passes. The id of the event is the
/// idempotency key, so a second delivery gets the stored `202` and records no second job.
const stripeWebhook = Endpoint<IncomingStripeEvent>.post(
  '/webhooks/stripe',
  name: 'StripeWebhook',
  incoming: RequestContract(name: 'IncomingStripeWebhook', read: _readWebhook, body: .required),
  authentication: .required,
  access: Access(credentials: {.webhook}),
  idempotency: StripeWebhookAuthenticator.idempotency,
  rateLimits: [RateLimit.exempt(reason: 'signed by Stripe, which limits its own retries')],
  maxBodyBytes: 512 * 1024,
  description: 'Receive an event of Stripe.',
  responses: {202: ResponseSpec.empty()},
);

/// Records a job for each known event, and gives `202` at once. The job does the work later, with retries.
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
        ctx.effects.enqueue(markOrderPaid, event);
    }
    return Reply.accepted();
  }
}

/// The route of the webhook, with its own authenticator. A user token does not authenticate it.
Route<Object?, PaymentsRoot> stripeRoute({Clock clock = const Clock.system()}) => Route.of(
  stripeWebhook,
  (_) => const StripeWebhookHandler(),
  authenticator: WebhookAuthenticator<PaymentsRoot>.stripe(secrets: (root) => root.secrets, clock: clock),
);
```

The job:

<!-- sample: ../../examples/cookbook/webhook_to_job/lib/payments.dart#job -->
```dart
/// The job that marks the order of a successful payment as paid. The runner retries a failed attempt.
const markOrderPaid = Job<IncomingStripeEvent, PaymentsRoot>(
  name: 'MarkOrderPaid',
  incoming: IncomingStripeEvent.contract,
  create: MarkOrderPaidHandler.new,
  retry: RetryPolicy(
    maxAttempts: 8,
    backoff: Backoff.exponential(first: Duration(seconds: 30), max: Duration(hours: 1)),
  ),
);

/// Marks the order as paid. A second run for the same event changes nothing, so a retry is safe.
final class MarkOrderPaidHandler extends JobHandler<IncomingStripeEvent> {
  /// Makes the handler.
  MarkOrderPaidHandler(this.root);

  /// The root of the app.
  final PaymentsRoot root;

  @override
  Future<Checked<JobOutcome>> run(IncomingStripeEvent event, JobContext ctx) async {
    if (event case PaymentIntentSucceeded(:final paymentIntent)) {
      final orderId = paymentIntent.metadata['orderId'] ?? '';
      return Pass(switch (root.orders[orderId]) {
        null => JobOutcome.cancelled(reason: 'the order $orderId is not known'),
        .paid => const JobOutcome.done(note: 'already paid'),
        .open => _paid(orderId),
      });
    }
    return const Pass(JobOutcome.done(note: 'not handled'));
  }

  JobOutcome _paid(String orderId) {
    root.orders[orderId] = .paid;
    return const JobOutcome.done();
  }
}
```

The app needs a unit of work, an outbox, a job store and an idempotency store. The recipe keeps them in memory, with
the stores of `cadence_test`:

<!-- sample: ../../examples/cookbook/webhook_to_job/lib/app.dart#app -->
```dart
/// Builds the app from the [root]. The function does no I/O.
///
/// The jobs need a unit of work, an outbox and a job store: the engine adds each job to the outbox in the
/// transaction of the request, and the relay moves it to the queue. The webhook route has its own authenticator,
/// so the app needs no [auth].
Checked<SimpleApp<PaymentsRoot>> buildPaymentsApp(
  PaymentsRoot root, {
  Authenticator<PaymentsRoot>? auth,
  SecurityPolicy security = const SecurityPolicy.strict(),
  LogPolicy? logs,
  Clock clock = const Clock.system(),
}) => App.build(
  routes: [stripeRoute(clock: clock)],
  root: root,
  work: paymentsWork,
  effects: EffectHandling(outbox: (root) => root.outbox),
  jobs: Jobs(registry: paymentJobs, store: (root) => root.jobs),
  idempotency: IdempotencyKeys(store: (root) => root.idempotency),
  authenticator: auth,
  security: security,
  observability: logs == null ? const Observability.stdout() : Observability(logs: logs),
);
```

`bin/server.dart` runs the server with `serveShelf(…, jobs: true)`, so the workers and the relay run in the server
process. To try it on a local machine:

```sh
STRIPE_WEBHOOK_SECRET=whsec_local_signing_key dart run bin/server.dart
cadence webhook send stripe payment_intent.succeeded --secret whsec_local_signing_key
```

## The tests

`MkWebhook.stripe` signs a sample event as Stripe does. `app.jobs` runs the jobs in the test:

<!-- sample: ../../examples/cookbook/webhook_to_job/test/payments_test.dart#test -->
```dart
test('a signed event gets 202 and records one job; the job marks the order as paid', () async {
  final stripe = MkWebhook.stripe(secret: 'whsec_test_signing_key', clock: clock);
  final res = await app.send(stripe.sign(StripeSamples.paymentIntentSucceeded(orderId: 'ord_1')));
  expect(res, hasStatus(202));
  expect(root.orders['ord_1'], OrderState.open, reason: 'the webhook only records the job');

  await app.jobs.runDue();
  expect(root.orders['ord_1'], OrderState.paid);
});

test('a second delivery of the same event gets the stored 202 and records no second job', () async {
  final stripe = MkWebhook.stripe(secret: 'whsec_test_signing_key', clock: clock);
  final event = stripe.sign(StripeSamples.paymentIntentSucceeded(id: 'evt_1', orderId: 'ord_1'));
  expect(await app.send(event), hasStatus(202));
  expect(await app.send(event), hasStatus(202));
  await app.jobs.relay();
  expect(app.jobs.queued, hasLength(1));
});
```

`expectWebhookConvention` checks the whole convention: no signature, a wrong secret, a changed body, an old
signature, a repeated event, an unknown event type, a user token, and the old secret of a rotation:

<!-- sample: ../../examples/cookbook/webhook_to_job/test/payments_test.dart#convention -->
```dart
test('the webhook keeps the whole convention, with the old secret of a rotation', () async {
  await expectWebhookConvention(
    app,
    stripeWebhook,
    signer: MkWebhook.stripe(secret: 'whsec_new_signing_key', clock: clock),
    sample: StripeSamples.paymentIntentSucceeded(),
    rotatedSecret: 'whsec_test_signing_key',
  );
});
```

The recipe also tests a job for an unknown order, which is cancelled, and a request with no signature, which gets
`401`.

## Variations

- **Postgres.** Use `PgIdempotencyStore`, `PgOutboxStore`, `PgJobStore` and `PgUnitOfWork` of `cadence_sql`. Then the
  job is in the queue only if the transaction of the request commits.
- **AWS Lambda.** An SQS queue starts the job. See
  [Running on AWS Lambda](../runtimes/lambda.md).
- **Another provider.** `cadence add webhook stripe` writes this route and job for a new service. For another
  provider, see [the providers](../guides/webhooks.md#providers) of the guide to incoming webhooks.

## See also

- [Background jobs and schedules](../guides/jobs.md): the retries and the outcomes of a job.
