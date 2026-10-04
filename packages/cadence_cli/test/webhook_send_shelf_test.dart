// `cadence webhook send` triggers the Stripe-style example, served on shelf on localhost.
import 'package:cadence/cadence.dart';
import 'package:cadence_cli/cadence_cli.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_shelf/cadence_shelf.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:cadence_webhooks/cadence_webhooks.dart';
import 'package:test/test.dart';

Checked<IncomingStripeEvent> _readWebhook(RequestReader r) {
  final body = r.body(IncomingStripeEvent.contract.schema);
  return r.build(() => body());
}

const _stripeWebhook = Endpoint<IncomingStripeEvent>.post(
  '/webhooks/stripe',
  name: 'StripeWebhook',
  incoming: RequestContract(name: 'IncomingStripeWebhook', read: _readWebhook, body: BodyRule.required),
  authentication: Authentication.required,
  access: Access(credentials: {CredentialKind.webhook}),
  idempotency: StripeWebhookAuthenticator.idempotency,
  responses: {202: ResponseSpec.empty()},
);

final class _Handler extends ActionHandler<IncomingStripeEvent> {
  const _Handler();

  @override
  Future<Reply> handle(IncomingStripeEvent incoming, RequestContext ctx) async {
    if (incoming is! UnknownStripeEvent && incoming is! UnreadableStripeEvent) {
      ctx.effects.enqueue(_process, incoming);
    }
    return Reply.accepted();
  }
}

final _process = Job<IncomingStripeEvent, String>(
  name: 'ProcessStripeEvent',
  incoming: IncomingStripeEvent.contract,
  create: (_) => const _Done(),
);

final class _Done extends JobHandler<IncomingStripeEvent> {
  const _Done();

  @override
  Future<Checked<JobOutcome>> run(IncomingStripeEvent event, JobContext ctx) async => const Pass(JobOutcome.done());
}

void main() {
  test('webhook send gives a delivery that the example verifies, deduplicates and records as a job', () async {
    final app = MkApp<String>(
      routes: [
        Route.of(
          _stripeWebhook,
          (_) => const _Handler(),
          authenticator: WebhookAuthenticator<String>.stripe(secrets: (_) => ['whsec_dev']),
        ),
      ],
      dependencies: 'deps',
      jobs: JobRegistry([_process]),
    );
    final server = (await startShelf(() async => Pass(app.app), port: 0, out: StringBuffer())).valueOrNull!;
    addTearDown(server.close);
    final out = StringBuffer();
    final err = StringBuffer();
    Future<int> send(List<String> options) => webhookSend(
      WebhookSendOptions.parse([
        'send',
        'stripe',
        'payment_intent.succeeded',
        '--to',
        '${server.url}/webhooks/stripe',
        ...options,
      ])!,
      out: out,
      err: err,
      environment: const {'CADENCE_WEBHOOK_SECRET': 'whsec_dev'},
    );

    expect(await send(const ['--id', 'evt_local_1']), exitOk);
    expect(await send(const ['--id', 'evt_local_1']), exitOk);
    expect(await send(const ['--secret', 'whsec_wrong']), exitProblem);
    await server.stop();
    expect(err.toString(), isEmpty);
    expect(out.toString(), contains('evt_local_1: 202'));
    expect(out.toString(), contains(': 401'));
    // The second delivery of evt_local_1 is a replay, so the app has one job.
    expect(app.jobs.queued.map((job) => job.name), ['ProcessStripeEvent']);
  });
}
