import 'package:cadence/cadence.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:cadence_webhooks/cadence_webhooks.dart';
import 'package:cadence_webhooks/testing.dart';
import 'package:cookbook_webhook_to_job/app.dart';
import 'package:cookbook_webhook_to_job/payments.dart';
import 'package:test/test.dart';

void main() {
  late MkClock clock;
  late PaymentsRoot root;
  late MkApp<PaymentsRoot> app;

  setUp(() {
    clock = MkClock(DateTime.utc(2026, 12, 9, 12));
    root = PaymentsRoot(secrets: ['whsec_new_signing_key', 'whsec_test_signing_key'], orders: {'ord_1': .open});
    app = MkApp(
      routes: [stripeRoute(clock: clock)],
      dependencies: root,
      jobs: Jobs(registry: paymentJobs),
      clock: clock,
    );
  });

  // #docregion test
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
  // #enddocregion test

  // #docregion convention
  test('the webhook keeps the whole convention, with the old secret of a rotation', () async {
    await expectWebhookConvention(
      app,
      stripeWebhook,
      signer: MkWebhook.stripe(secret: 'whsec_new_signing_key', clock: clock),
      sample: StripeSamples.paymentIntentSucceeded(),
      rotatedSecret: 'whsec_test_signing_key',
    );
  });
  // #enddocregion convention

  test('the job of an unknown order is cancelled, and a second run of a paid order changes nothing', () async {
    final stripe = MkWebhook.stripe(secret: 'whsec_test_signing_key', clock: clock);
    await app.send(stripe.sign(StripeSamples.paymentIntentSucceeded(id: 'evt_9', orderId: 'ord_9')));
    final report = await app.jobs.runDue();
    final decision = report.ran(markOrderPaid).single.decision;
    expect((decision.next, decision.note), (JobNext.cancelled, 'the order ord_9 is not known'));

    root.orders['ord_1'] = .paid;
    await app.send(stripe.sign(StripeSamples.paymentIntentSucceeded(id: 'evt_2', orderId: 'ord_1')));
    await app.jobs.runDue();
    expect(root.orders['ord_1'], OrderState.paid);
  });

  test('a request with no signature gets 401', () async {
    final unsigned = await app.send(
      MkRequest.post('/webhooks/stripe', data: StripeSamples.paymentIntentSucceeded(orderId: 'ord_1')),
    );
    expect(unsigned, hasProblem(status: 401));
  });

  test('the app builds with the outbox, the job store and the idempotency store', () {
    expect(buildPaymentsApp(toolingRoot()).valueOrNull, isNotNull);
  });
}
