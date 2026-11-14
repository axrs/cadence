// The Stripe-style example: verify, deduplicate, record a job, return 202, and process later.
import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:cadence_webhooks/cadence_webhooks.dart';
import 'package:cadence_webhooks/testing.dart';
import 'package:test/test.dart';

/// The dependencies of the example: the secrets of the endpoint, and the orders that a job marks as paid.
final class ShopDeps {
  ShopDeps(this.secrets);
  final List<String> secrets;
  final paid = <String>[];
}

Checked<IncomingStripeEvent> readWebhook(RequestReader r) {
  final body = r.body(IncomingStripeEvent.contract.schema);
  return r.build(() => body.value);
}

const stripeWebhook = Endpoint<IncomingStripeEvent>.post(
  '/webhooks/stripe',
  name: 'StripeWebhook',
  incoming: RequestContract(name: 'IncomingStripeWebhook', read: readWebhook, body: .required),
  authentication: .required,
  access: Access(credentials: {.webhook}),
  idempotency: StripeWebhookAuthenticator.idempotency,
  maxBodyBytes: 512 * 1024,
  responses: {202: ResponseSpec.empty()},
);

final class StripeWebhookHandler extends ActionHandler<IncomingStripeEvent> {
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

final processStripeEvent = Job<IncomingStripeEvent, ShopDeps>(
  name: 'ProcessStripeEvent',
  incoming: IncomingStripeEvent.contract,
  create: (deps) => ProcessStripeEventHandler(deps),
);

final class ProcessStripeEventHandler extends JobHandler<IncomingStripeEvent> {
  ProcessStripeEventHandler(this.deps);
  final ShopDeps deps;

  @override
  Future<Checked<JobOutcome>> run(IncomingStripeEvent event, JobContext ctx) async {
    if (event case PaymentIntentSucceeded(:final paymentIntent)) {
      deps.paid.add(paymentIntent.metadata['orderId'] ?? '');
      return const Pass(JobOutcome.done());
    }
    return const Pass(JobOutcome.done(note: 'not handled'));
  }
}

void main() {
  late MkClock clock;
  late MkApp<ShopDeps> app;

  MkApp<ShopDeps> example({
    List<String> secrets = const ['whsec_new_signing_key', 'whsec_test_signing_key'],
    ReplayWindow? replay,
  }) => MkApp<ShopDeps>(
    routes: [
      Route.of(
        stripeWebhook,
        (_) => const StripeWebhookHandler(),
        authenticator: WebhookAuthenticator<ShopDeps>.stripe(
          secrets: (deps) => deps.secrets,
          clock: clock,
          replay: replay,
        ),
      ),
    ],
    dependencies: ShopDeps(secrets),
    jobs: Jobs(registry: JobRegistry([processStripeEvent])),
    clock: clock,
  );

  setUp(() {
    clock = MkClock(DateTime.utc(2026, 12, 8, 12));
    app = example();
  });

  test('a valid event enqueues one job and returns 202, and the job marks the order as paid', () async {
    final stripe = MkWebhook.stripe(clock: clock);
    final res = await app.send(stripe.sign(StripeSamples.paymentIntentSucceeded(orderId: 'ord_1')));
    expect(res, hasStatus(202));
    expect(app.jobs.queued.map((job) => job.name), ['ProcessStripeEvent']);
    await app.jobs.runDue();
    expect(app.dependencies.paid, ['ord_1']);
  });

  test('an unknown event type is 202 with the note webhook.ignored, and enqueues nothing', () async {
    final stripe = MkWebhook.stripe(clock: clock);
    final res = await app.send(stripe.sign(stripe.withUnknownType(StripeSamples.chargeRefunded())));
    expect(res, hasStatus(202));
    expect(res.trace, hasNote('webhook.ignored', 'mk.unknown_type'));
    expect(app.jobs.queued, isEmpty);
  });

  test('the whole convention, with the rotated secret', () async {
    await expectWebhookConvention(
      app,
      stripeWebhook,
      signer: MkWebhook.stripe(secret: 'whsec_test_signing_key', clock: clock),
      sample: StripeSamples.paymentIntentSucceeded(),
      rotatedSecret: 'whsec_new_signing_key',
    );
  });

  test('the whole convention, with a replay window', () async {
    await expectWebhookConvention(
      example(replay: ReplayWindow(const Duration(minutes: 10))),
      stripeWebhook,
      signer: MkWebhook.stripe(secret: 'whsec_test_signing_key', clock: clock),
      sample: StripeSamples.paymentIntentSucceeded(),
    );
  });

  test('the convention fails for a handler that processes an unknown type as a failure', () async {
    final strict = MkApp<ShopDeps>(
      routes: [
        Route.of(
          stripeWebhook,
          (_) => const _StrictHandler(),
          authenticator: WebhookAuthenticator<ShopDeps>.stripe(secrets: (deps) => deps.secrets, clock: clock),
        ),
      ],
      dependencies: ShopDeps(const ['whsec_test_signing_key']),
      jobs: Jobs(registry: JobRegistry([processStripeEvent])),
      clock: clock,
    );
    await expectLater(
      expectWebhookConvention(
        strict,
        stripeWebhook,
        signer: MkWebhook.stripe(clock: clock),
        sample: StripeSamples.paymentIntentSucceeded(),
      ),
      throwsA(isA<TestFailure>().having((failure) => failure.message, 'message', contains('step 7'))),
    );
  });
}

/// A handler that breaks the convention: it gives 400 for an unknown type, so the provider retries.
final class _StrictHandler extends ActionHandler<IncomingStripeEvent> {
  const _StrictHandler();

  @override
  Future<Reply> handle(IncomingStripeEvent incoming, RequestContext ctx) async {
    if (incoming is UnknownStripeEvent) return Reply.fail(const InvalidFormat(Format.pattern('stripe_event_type')));
    ctx.effects.enqueue(processStripeEvent, incoming);
    return Reply.accepted();
  }
}
