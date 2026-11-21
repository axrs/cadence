import 'package:cadence/cadence.dart';
import 'package:cadence_doc_samples/guides/webhooks.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:cadence_webhooks/cadence_webhooks.dart';
import 'package:cadence_webhooks/testing.dart';
import 'package:test/test.dart';

// The tests of the README of `cadence_webhooks`.
void main() {
  final clock = MkClock(DateTime.utc(2026, 12, 9, 12));
  late MkApp<PaymentDeps> app;

  setUp(() {
    app = MkApp(
      routes: [stripeRoute(clock: clock)],
      dependencies: PaymentDeps(['whsec_test_signing_key', 'whsec_new_signing_key']),
      jobs: Jobs(registry: JobRegistry([processStripeEvent])),
      clock: clock,
    );
  });

  // #docregion tests
  final stripe = MkWebhook.stripe(secret: 'whsec_test_signing_key', clock: clock);

  test('a signed event gets 202', () async {
    final res = await app.send(stripe.sign(StripeSamples.paymentIntentSucceeded(orderId: 'ord_1')));
    expect(res, hasStatus(202));
  });

  test(
    'the whole convention',
    () => expectWebhookConvention(
      app,
      stripeWebhook,
      signer: stripe,
      sample: StripeSamples.paymentIntentSucceeded(),
      rotatedSecret: 'whsec_new_signing_key',
    ),
  );
  // #enddocregion tests
}
