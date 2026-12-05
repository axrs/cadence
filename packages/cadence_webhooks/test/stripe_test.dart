import 'dart:convert';

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_webhooks/cadence_webhooks.dart';
import 'package:crypto/crypto.dart';
import 'package:test/test.dart';

final class FixedClock implements Clock {
  const FixedClock(this.time);
  final DateTime time;
  @override
  DateTime now() => time;
}

final now = DateTime.utc(2026, 12, 8, 12);
final t = now.millisecondsSinceEpoch ~/ 1000;
const secret = 'whsec_test_signing_key';

String v1(String body, {String key = secret, int? at}) =>
    Hmac(sha256, utf8.encode(key)).convert(utf8.encode('${at ?? t}.$body')).toString();

RawRequest request(String body, String? signature) => RawRequest(
  method: HttpMethod.post,
  uri: Uri.parse('/webhooks/stripe'),
  headers: Headers.of({'stripe-signature': ?signature}),
  body: RequestBody.bytes(utf8.encode(body)),
  meta: const RequestMeta(requestId: RequestId('req_1'), source: 'test'),
);

Map<String, Object?> event(String type, Map<String, Object?> object, {Map<String, Object?> extra = const {}}) => {
  'id': 'evt_1',
  'object': 'event',
  'type': type,
  'created': t,
  'livemode': false,
  'data': {'object': object},
  ...extra,
};

const paymentIntent = {
  'id': 'pi_1',
  'object': 'payment_intent',
  'amount': 1999,
  'currency': 'aud',
  'metadata': {'orderId': 'ord_1'},
  'status': 'succeeded',
};

Checked<IncomingStripeEvent> parse(Object? data) => IncomingStripeEvent.contract.schema.parse(data);

void main() {
  group('StripeWebhookAuthenticator', () {
    final stripe = StripeWebhookAuthenticator<List<String>>(
      secrets: (secrets) => secrets,
      clock: FixedClock(now),
    );
    const body = '{"id":"evt_1"}';

    test('a Stripe-Signature with the right v1 gives the identity webhook:stripe', () async {
      final outcome = await stripe.authenticate(request(body, 't=$t,v1=${v1(body)}'), [secret]);
      final identity = (outcome as Authenticated).identity;
      expect(identity.subject, 'webhook:stripe');
      expect(identity.claims['signedAt'], now.toIso8601String());
    });

    test('any v1 value can agree, and a v0 value is ignored', () async {
      final header = 't=$t,v0=${v1(body)},v1=${v1(body, key: 'whsec_old_signing_key')},v1=${v1(body)}';
      expect(await stripe.authenticate(request(body, header), [secret]), isA<Authenticated>());
      final onlyV0 = 't=$t,v0=${v1(body)}';
      expect(await stripe.authenticate(request(body, onlyV0), [secret]), isA<Refused>());
    });

    test('a header without t, or a signature 6 minutes old, is refused', () async {
      expect(await stripe.authenticate(request(body, 'v1=${v1(body)}'), [secret]), isA<Refused>());
      final old = t - 360;
      final outcome = await stripe.authenticate(request(body, 't=$old,v1=${v1(body, at: old)}'), [secret]);
      final kind = (outcome as Refused).issues.single.kind as AuthenticationInvalid;
      expect(kind.reason, 'timestamp');
    });

    test('a t out of the range of a DateTime is refused, and does not throw', () async {
      for (final huge in ['99999999999999', '-1']) {
        final outcome = await stripe.authenticate(request(body, 't=$huge,v1=${v1(body)}'), [secret]);
        expect(outcome, isA<Refused>(), reason: huge);
      }
    });

    test('WebhookAuthenticator.stripe makes the same preset, with a tolerance of 300 seconds', () {
      final preset = WebhookAuthenticator<List<String>>.stripe(secrets: (secrets) => secrets);
      expect(preset, isA<StripeWebhookAuthenticator<List<String>>>());
      expect(preset.tolerance, const Duration(seconds: 300));
      expect(preset.scheme, 'stripe-signature');
    });

    test('without the header, the scheme is stripe-signature', () async {
      final outcome = await stripe.authenticate(request(body, null), [secret]);
      expect(((outcome as Refused).issues.single.kind as AuthenticationRequired).scheme, 'stripe-signature');
    });
  });

  group('IncomingStripeEvent', () {
    test('payment_intent.succeeded parses, and the fields that the contract does not read are ignored', () {
      final parsed = parse(event('payment_intent.succeeded', paymentIntent, extra: {'api_version': '2026-01-01'}));
      final value = (parsed as Pass<IncomingStripeEvent>).value as PaymentIntentSucceeded;
      expect(value.id, 'evt_1');
      expect(value.created, now);
      expect(value.paymentIntent.amount, 1999);
      expect(value.paymentIntent.metadata, {'orderId': 'ord_1'});
    });

    test('charge.refunded gives the ids of the refunds, and no refunds is an empty list', () {
      final charge = {
        'id': 'ch_1',
        'amount_refunded': 500,
        'refunds': {
          'object': 'list',
          'data': [
            {'id': 're_1'},
            {'id': 're_2'},
          ],
        },
      };
      final value = (parse(event('charge.refunded', charge)) as Pass).value as ChargeRefunded;
      expect(value.charge.refundIds, ['re_1', 're_2']);
      final empty = (parse(event('charge.refunded', {'id': 'ch_2', 'amount_refunded': 0})) as Pass).value;
      expect((empty as ChargeRefunded).charge.refundIds, isEmpty);
    });

    test('an unknown type is an UnknownStripeEvent with the full object', () {
      final data = event('customer.created', {'id': 'cus_1'});
      final value = (parse(data) as Pass).value as UnknownStripeEvent;
      expect((value.type, value.id, value.created), ('customer.created', 'evt_1', now));
      expect(value.toData(), data);
    });

    test('a known type without a field that the app needs is an UnreadableStripeEvent with the issues', () {
      final data = event('payment_intent.succeeded', {'id': 'pi_1', 'currency': 'aud'});
      final value = (parse(data) as Pass).value as UnreadableStripeEvent;
      expect(value.type, 'payment_intent.succeeded');
      expect([for (final issue in value.issues) issue.at.pointer], ['/data/object/amount']);
      expect(value.toData(), data);
    });

    test('a body that is not an object gives an issue', () {
      expect(parse(const ['evt_1']), isA<Fail<IncomingStripeEvent>>());
    });

    test('toData gives the form of Stripe, and the contract reads it again', () {
      final first = (parse(event('payment_intent.succeeded', paymentIntent)) as Pass).value as IncomingStripeEvent;
      final again = (parse(IncomingStripeEvent.contract.toData(first)) as Pass).value as PaymentIntentSucceeded;
      expect(again.paymentIntent.metadata, {'orderId': 'ord_1'});
      expect(again.created, now);
    });
  });
}
