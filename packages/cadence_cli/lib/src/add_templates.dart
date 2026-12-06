part of 'add_command.dart';

const _jobFile = r'''
/// The job `__Job__`.
library;

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';

/// The input of the job `__Job__`: a text.
// The input is a text, not a class, so the generator cannot write this contract.
// ignore: cadence_lints/prefer_generated_contracts
const __jobCamel__Input = Contract<String>(name: '__Job__Input', schema: TextRule(minLength: 1), toData: _same);

Object? _same(String value) => value;

/// Gives the job `__Job__` for the dependencies `D` of the app.
///
/// Add it to the `JobRegistry` of the app, for example `JobRegistry([__jobCamel__Job<YourDeps>()])`. Enqueue it
/// from a handler with `ctx.effects.enqueue(__jobCamel__Job<YourDeps>(), input)`.
Job<String, D> __jobCamel__Job<D>() => Job<String, D>(name: '__Job__', incoming: __jobCamel__Input, create: _create);

__Job__Handler _create(Object? _) => const __Job__Handler();

/// Runs the job `__Job__`.
final class __Job__Handler extends JobHandler<String> {
  /// Makes the handler.
  const __Job__Handler();

  @override
  Future<Checked<JobOutcome>> run(String job, JobContext ctx) async {
    // TODO: Do the work of the job here. To try the job again later, return a `Fail`.
    return const Pass(JobOutcome.done());
  }
}
''';

const _jobTest = r'''
import 'package:__package__/jobs/__job___job.dart';
import 'package:cadence/cadence.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:test/test.dart';

void main() {
  test('__Job__ runs, and is done', () async {
    final job = __jobCamel__Job<Object?>();
    final app = MkApp<Object?>(routes: const [], deps: null, jobs: Jobs(registry: JobRegistry([job])));
    await app.jobs.enqueue(job, 'an input');
    final report = await app.jobs.runDue();
    expect(report.ran(job).single.decision.next, JobNext.done);
  });
}
''';

const _stripeFile = r'''
/// The incoming webhook of Stripe.
library;

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_webhooks/cadence_webhooks.dart';

Checked<IncomingStripeEvent> _read(RequestReader r) {
  final body = r.body(IncomingStripeEvent.contract.schema);
  return r.build(() => body.value);
}

/// `POST /webhooks/stripe`: an event from Stripe.
///
/// Only a request with a correct signature gets to the handler. The handler gives `202`, also for an event type
/// that it does not know, so Stripe does not send the event again.
const stripeWebhook = Endpoint<IncomingStripeEvent>.post(
  '/webhooks/stripe',
  name: 'StripeWebhook',
  // The body is the event of `cadence_webhooks`, not a class of the service.
  // Thus the generator cannot write this contract.
  // ignore: cadence_lints/prefer_generated_contracts
  incoming: RequestContract(name: 'IncomingStripeWebhook', read: _read, body: BodyRule.required),
  authentication: Authentication.required,
  access: Access(credentials: {CredentialKind.webhook}),
  idempotency: StripeWebhookAuthenticator.idempotency,
  maxBodyBytes: WebhookAuthenticator.defaultMaxBodyBytes,
  responses: {202: ResponseSpec.empty()},
);

/// Gives the route of [stripeWebhook] for the dependencies `D` of the app.
///
/// The [secrets] function gives the signing secrets of the endpoint, the newest first. During a rotation, give two.
/// Add [processStripeEventJob] to the `JobRegistry` of the app too: the handler enqueues it.
Route<IncomingStripeEvent, D> stripeWebhookRoute<D>(
  List<String> Function(D deps) secrets, {
  Clock clock = const Clock.system(),
}) => Route.of(
  stripeWebhook,
  (_) => StripeWebhookHandler<D>(),
  authenticator: WebhookAuthenticator<D>.stripe(secrets: secrets, clock: clock),
);

/// Accepts each event from Stripe, and enqueues the job [processStripeEventJob] for each event that it knows.
///
/// The handler does no work with the event. The job does it later, so Stripe gets the `202` quickly.
final class StripeWebhookHandler<D> extends ActionHandler<IncomingStripeEvent> {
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
        ctx.effects.enqueue(processStripeEventJob<D>(), event);
    }
    return Reply.accepted();
  }
}

/// Gives the job that processes an event from Stripe, for the dependencies `D` of the app.
Job<IncomingStripeEvent, D> processStripeEventJob<D>() =>
    Job<IncomingStripeEvent, D>(name: 'ProcessStripeEvent', incoming: IncomingStripeEvent.contract, create: _create);

ProcessStripeEventHandler _create(Object? _) => const ProcessStripeEventHandler();

/// Processes one event from Stripe.
final class ProcessStripeEventHandler extends JobHandler<IncomingStripeEvent> {
  /// Makes the handler.
  const ProcessStripeEventHandler();

  @override
  Future<Checked<JobOutcome>> run(IncomingStripeEvent event, JobContext ctx) async {
    // TODO: Do the work for each type of event that the service uses, for example `PaymentIntentSucceeded`.
    return const Pass(JobOutcome.done());
  }
}
''';

const _stripeTest = r'''
import 'package:__package__/webhooks/stripe_webhook.dart';
import 'package:cadence/cadence.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:cadence_test/webhooks.dart';
import 'package:cadence_webhooks/cadence_webhooks.dart';
import 'package:test/test.dart';

void main() {
  final clock = MkClock(DateTime.utc(2026, 12, 9, 12));
  final app = MkApp<Object?>(
    routes: [stripeWebhookRoute<Object?>((_) => const ['whsec_new_signing_key', 'whsec_test_signing_key'], clock: clock)],
    deps: null,
    jobs: Jobs(registry: JobRegistry([processStripeEventJob<Object?>()])),
    clock: clock,
  );

  test('an event with a correct signature gets 202, and enqueues one job', () async {
    final stripe = MkWebhook.stripe(clock: clock);
    expect(await app.send(stripe.sign(StripeSamples.paymentIntentSucceeded())), hasStatus(202));
    expect(app.jobs.queued.map((job) => job.name), ['ProcessStripeEvent']);
    await app.jobs.runDue();
  });

  test('the webhook follows the whole convention, with the rotated secret', () async {
    await expectWebhookConvention(
      app,
      stripeWebhook,
      signer: MkWebhook.stripe(secret: 'whsec_test_signing_key', clock: clock),
      sample: StripeSamples.paymentIntentSucceeded(),
      rotatedSecret: 'whsec_new_signing_key',
    );
  });
}
''';
