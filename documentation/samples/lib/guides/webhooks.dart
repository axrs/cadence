/// The samples of the guide to incoming webhooks.
library;

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_webhooks/cadence_webhooks.dart';

/// The dependencies: the signing secrets of the endpoint, newest first, and the orders that a job marks as paid.
final class PaymentDeps {
  /// Makes the dependencies with the [secrets].
  PaymentDeps(this.secrets);

  /// The signing secrets, newest first.
  final List<String> secrets;

  /// The ids of the paid orders.
  final paid = <String>[];
}

Checked<IncomingStripeEvent> _readWebhook(RequestReader r) {
  final body = r.body(IncomingStripeEvent.contract.schema);
  return r.build(() => body());
}

// #docregion endpoint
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
// #enddocregion endpoint

// #docregion handler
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
// #enddocregion handler

// #docregion route
/// The route of the webhook, with its own authenticator. A user token does not authenticate it.
Route<Object?, PaymentDeps> stripeRoute({Clock clock = const Clock.system()}) => Route.of(
  stripeWebhook,
  (_) => const StripeWebhookHandler(),
  authenticator: WebhookAuthenticator<PaymentDeps>.stripe(secrets: (deps) => deps.secrets, clock: clock),
);
// #enddocregion route
