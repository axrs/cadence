/// The webhook of Stripe, and the job that marks an order as paid.
library;

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_test/cadence_test.dart' show FakeIdempotencyStore, FakeJobStore, FakeOutboxStore;
import 'package:cadence_webhooks/cadence_webhooks.dart';

/// The state of an order.
enum OrderState {
  /// The order waits for its payment.
  open,

  /// The order is paid.
  paid,
}

/// The root of the recipe: the signing secrets, the stores and the orders, in memory.
final class PaymentsRoot {
  /// Makes the root with the signing [secrets], newest first, and the [orders].
  PaymentsRoot({required this.secrets, Map<String, OrderState>? orders})
    : orders = orders ?? {},
      idempotency = FakeIdempotencyStore(),
      outbox = FakeOutboxStore(),
      jobs = FakeJobStore();

  /// The signing secrets of the endpoint, newest first. Keep the old secret during a rotation.
  final List<String> secrets;

  /// The state of each order, by id.
  final Map<String, OrderState> orders;

  /// The idempotency keys. The id of each event is its key, so a second delivery gets the stored `202`.
  final FakeIdempotencyStore idempotency;

  /// The outbox. The engine adds the job to it in the transaction of the request.
  final FakeOutboxStore outbox;

  /// The queue of the jobs.
  final FakeJobStore jobs;
}

Checked<IncomingStripeEvent> _readWebhook(RequestReader r) {
  final body = r.body(IncomingStripeEvent.contract.schema);
  return r.build(() => body());
}

// #docregion endpoint
/// `POST /webhooks/stripe`. Only a delivery with the signature of Stripe passes. The id of the event is the
/// idempotency key, so a second delivery gets the stored `202` and records no second job.
const stripeWebhook = Endpoint<IncomingStripeEvent>.post(
  '/webhooks/stripe',
  name: 'StripeWebhook',
  incoming: RequestContract(name: 'IncomingStripeWebhook', read: _readWebhook, body: BodyRule.required),
  authentication: Authentication.required,
  access: Access(credentials: {CredentialKind.webhook}),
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
// #enddocregion endpoint

// #docregion job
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
        OrderState.paid => const JobOutcome.done(note: 'already paid'),
        OrderState.open => _paid(orderId),
      });
    }
    return const Pass(JobOutcome.done(note: 'not handled'));
  }

  JobOutcome _paid(String orderId) {
    root.orders[orderId] = OrderState.paid;
    return const JobOutcome.done();
  }
}
// #enddocregion job
