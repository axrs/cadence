// `cadence webhook send` triggers the Stripe-style example, served on shelf on localhost.
import 'package:cadence/cadence.dart';
import 'package:cadence_cli/cadence_cli.dart';
import 'package:cadence_cli/src/webhook_command.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_shelf/cadence_shelf.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:cadence_webhooks/cadence_webhooks.dart';
import 'package:test/test.dart';

Checked<IncomingStripeEvent> _readWebhook(RequestReader r) {
  final body = r.body(IncomingStripeEvent.contract.schema);
  return r.build(() => body.value);
}

const _stripeWebhook = Endpoint<IncomingStripeEvent>.post(
  '/webhooks/stripe',
  name: 'StripeWebhook',
  incoming: RequestContract(name: 'IncomingStripeWebhook', read: _readWebhook, body: .required),
  authentication: .required,
  access: Access(credentials: {.webhook}),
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
  group('webhook send to the Stripe-style example on shelf', () {
    late MkApp<String> app;
    late StringBuffer out;
    late StringBuffer err;
    late Future<int> Function(List<String>) send;
    setUp(() async {
      app = MkApp<String>(
        routes: [
          Route.of(
            _stripeWebhook,
            (_) => const _Handler(),
            authenticator: WebhookAuthenticator<String>.stripe(secrets: (_) => ['whsec_dev_signing_key']),
          ),
        ],
        deps: 'deps',
        jobs: Jobs(registry: JobRegistry([_process])),
      );
      final server = (await startShelf(() async => Pass(app.app), port: 0, out: StringBuffer())).valueOrNull!;
      addTearDown(server.close);
      out = StringBuffer();
      err = StringBuffer();
      send = (options) => webhookSend(
        WebhookSendOptions.tryParse([
          'send',
          'stripe',
          'payment_intent.succeeded',
          '--to',
          '${server.uri}/webhooks/stripe',
          ...options,
        ])!,
        out: out,
        err: err,
        environment: const {'CADENCE_WEBHOOK_SECRET': 'whsec_dev_signing_key'},
      );
    });

    test('gives a delivery that the example verifies and records as a job', () async {
      expect(await send(const ['--id', 'evt_local_1']), exitOk);
      expect((err.toString(), out.toString().contains('evt_local_1: 202')), ('', true));
      expect(app.jobs.queued.map((job) => job.name), ['ProcessStripeEvent']);
    });

    test('a second delivery of the same id is a replay, so the app has one job', () async {
      await send(const ['--id', 'evt_local_1']);
      expect(await send(const ['--id', 'evt_local_1']), exitOk);
      expect(app.jobs.queued.map((job) => job.name), ['ProcessStripeEvent']);
    });

    test('a delivery with the wrong secret gives 401, and records no job', () async {
      expect(await send(const ['--secret', 'whsec_wrong_signing_key']), exitProblem);
      expect(out.toString(), contains(': 401'));
      expect(app.jobs.queued, isEmpty);
    });
  });
}
