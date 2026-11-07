import 'package:cadence/cadence.dart';
import 'package:cadence_doc_samples/guides/webhooks.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:cadence_webhooks/cadence_webhooks.dart';
import 'package:cadence_webhooks/testing.dart';
import 'package:test/test.dart';

// #docregion test
void main() {
  late MkClock clock;
  late MkApp<PaymentDeps> app;

  setUp(() {
    clock = MkClock(DateTime.utc(2026, 12, 9, 12));
    app = MkApp(
      routes: [stripeRoute(clock: clock)],
      dependencies: PaymentDeps(['whsec_new_signing_key', 'whsec_test_signing_key']),
      jobs: Jobs(registry: JobRegistry([processStripeEvent])),
      clock: clock,
    );
  });

  test('a signed event records one job and gets 202; the job marks the order as paid', () async {
    final stripe = MkWebhook.stripe(secret: 'whsec_test_signing_key', clock: clock);
    final res = await app.send(stripe.sign(StripeSamples.paymentIntentSucceeded(orderId: 'ord_1')));
    expect(res, hasStatus(202));
    await app.jobs.runDue();
    expect(app.dependencies.paid, ['ord_1']);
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
// #enddocregion test
