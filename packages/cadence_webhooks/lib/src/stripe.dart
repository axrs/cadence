/// The preset and the event contracts of Stripe.
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:crypto/crypto.dart';

import 'webhook_authenticator.dart';

/// The authenticator of Stripe webhooks.
///
/// The header `Stripe-Signature` has the form `t=<seconds>,v1=<hex>`, with one or more `v1` values. The signed
/// payload is `"$t.$body"`, and the HMAC key is the UTF-8 bytes of the full secret, for example `whsec_...`. The
/// default tolerance is 300 seconds. Stripe retries a delivery for 3 days, so keep each idempotency record for a
/// longer time.
final class StripeWebhookAuthenticator<D> extends WebhookAuthenticator<D> {
  /// Makes the authenticator. The [secrets] are the signing secrets of the endpoint, newest first.
  StripeWebhookAuthenticator({
    required super.secrets,
    super.tolerance = const Duration(seconds: 300),
    super.replay,
    super.clock,
    super.maxBodyBytes,
  }) : super(provider: 'stripe', scheme: 'stripe-signature');

  /// The time that Stripe retries a delivery: 3 days.
  static const retryWindow = Duration(days: 3);

  /// The idempotency of a Stripe webhook route.
  ///
  /// The key is the event id in the body. The engine keeps each response for 7 days, which is longer than
  /// [retryWindow].
  ///
  /// The scope is the subject `webhook:stripe`. Thus the id of a Stripe event cannot be the key of another caller.
  /// A delivery of the same event again gets the stored `202`, and the handler does not run again.
  static const idempotency = Idempotency.required(key: IdempotencyKeySource.body('id'), retention: Duration(days: 7));

  /// Gives the value of the header `Stripe-Signature` for the [body], signed with the [secret] at the time [at].
  ///
  /// Stripe signs in the same way. Use it to send a test delivery, for example with `cadence webhook send`.
  static String signatureHeader(String secret, DateTime at, List<int> body) {
    final t = at.millisecondsSinceEpoch ~/ Duration.millisecondsPerSecond;
    final v1 = Hmac(sha256, utf8.encode(secret)).convert([...utf8.encode('$t.'), ...body]);
    return 't=$t,v1=$v1';
  }

  @override
  WebhookSignature? signatureOf(RawRequest request, Uint8List body) {
    int? t;
    final signatures = <List<int>>[];
    for (final part in request.header(scheme)!.split(',')) {
      final at = part.indexOf('=');
      if (at < 1) continue;
      final value = part.substring(at + 1).trim();
      switch (part.substring(0, at).trim()) {
        case 't':
          t = int.tryParse(value);
        case 'v1':
          if (hexBytes(value) case final bytes when bytes.isNotEmpty) signatures.add(bytes);
      }
    }
    // A larger `t` than `_maxEpochSeconds` is not a time.
    if (t == null || t < 0 || t > _maxEpochSeconds || signatures.isEmpty) return null;
    return WebhookSignature(
      payload: [...utf8.encode('$t.'), ...body],
      signatures: signatures,
      signedAt: DateTime.fromMillisecondsSinceEpoch(t * Duration.millisecondsPerSecond, isUtc: true),
    );
  }
}

/// A Stripe event, as the body of a webhook delivery.
///
/// The contract is lenient. Stripe adds fields and event types with no notice:
///
/// * A field that the contract does not read is ignored.
/// * An event type that the contract does not know is an [UnknownStripeEvent].
/// * A known event type that does not parse is an [UnreadableStripeEvent], with the issues.
///
/// Thus no delivery of a correct JSON object gives a 4xx response.
sealed class IncomingStripeEvent {
  const IncomingStripeEvent({required this.id, required this.created});

  /// The id of the event, for example `evt_1`. Use it to deduplicate the deliveries.
  final String id;

  /// The time that Stripe made the event.
  final DateTime created;

  /// The type of the event, for example `payment_intent.succeeded`.
  String get type;

  /// The contract of the event.
  static const contract = Contract<IncomingStripeEvent>(
    name: 'IncomingStripeEvent',
    schema: Union(
      'type',
      {
        PaymentIntentSucceeded.eventType: ObjectRule(PaymentIntentSucceeded._read, strict: false),
        ChargeRefunded.eventType: ObjectRule(ChargeRefunded._read, strict: false),
      },
      unknown: UnknownStripeEvent.new,
      onVariantFailure: VariantFailure.keep(UnreadableStripeEvent.new),
    ),
    toData: _toData,
  );

  static Object? _toData(IncomingStripeEvent event) => event.toData();

  /// The event as Data, in the form of Stripe.
  Map<String, Object?> toData();

  static const _id = TextRule(
    maxLength: 255,
    pattern: r'^evt_\S+$',
    patternName: 'stripe_event_id',
    examples: ['evt_1'],
  );

  /// Reads `id`, `created` and the object of `data`, and builds the event with [make].
  static Checked<T> _event<T>(
    ObjectReader reader,
    Schema<Object?> object,
    T Function(String id, DateTime created, Object? object) make,
  ) {
    final id = reader.required('id', _id);
    final created = reader.required('created', const Integer(min: 0));
    final data = reader.required('data', ObjectRule((nested) => _object(nested, object), strict: false));
    return reader.build(() => make(id.value, _time(created.value), data.value));
  }

  static Checked<Object?> _object(ObjectReader reader, Schema<Object?> object) {
    final value = reader.required('object', object);
    return reader.build(() => value.value);
  }

  static DateTime _time(int seconds) =>
      .fromMillisecondsSinceEpoch(seconds * Duration.millisecondsPerSecond, isUtc: true);

  static int _seconds(DateTime time) => time.millisecondsSinceEpoch ~/ Duration.millisecondsPerSecond;

  Map<String, Object?> _data(Map<String, Object?> object) => {
    'id': id,
    'object': 'event',
    'type': type,
    'created': _seconds(created),
    'data': {'object': object},
  };
}

/// A payment intent of Stripe: the fields that the event `payment_intent.succeeded` needs.
final class StripePaymentIntent {
  /// Makes the payment intent.
  const StripePaymentIntent({required this.id, required this.amount, required this.currency, this.metadata = const {}});

  /// The id, for example `pi_1`.
  final String id;

  /// The amount in the smallest unit of the currency.
  final int amount;

  /// The currency in lower case, for example `aud`.
  final String currency;

  /// The metadata that the app gave to Stripe, for example `{'orderId': 'ord_1'}`.
  final Map<String, String> metadata;

  /// The rule of a payment intent. It is not strict.
  static const schema = ObjectRule<StripePaymentIntent>(_read, strict: false);

  static Checked<StripePaymentIntent> _read(ObjectReader reader) {
    final id = reader.required('id', const TextRule(minLength: 1));
    final amount = reader.required('amount', const Integer(min: 0));
    final currency = reader.required('currency', const TextRule(minLength: 3, maxLength: 3));
    final metadata = reader.withDefault<Map<String, String>>('metadata', const MapOf(TextRule()), const {});
    return reader.build(
      () => StripePaymentIntent(id: id.value, amount: amount.value, currency: currency.value, metadata: metadata.value),
    );
  }

  /// The payment intent as Data.
  Map<String, Object?> toData() => {
    'id': id,
    'object': 'payment_intent',
    'amount': amount,
    'currency': currency,
    'metadata': metadata,
  };
}

/// A charge of Stripe: the fields that the event `charge.refunded` needs.
final class StripeCharge {
  /// Makes the charge.
  const StripeCharge({required this.id, required this.amountRefunded, this.refundIds = const []});

  /// The id, for example `ch_1`.
  final String id;

  /// The amount that is refunded, in the smallest unit of the currency.
  final int amountRefunded;

  /// The ids of the refunds of the charge. The list can be empty.
  final List<String> refundIds;

  /// The rule of a charge. It is not strict.
  static const schema = ObjectRule<StripeCharge>(_read, strict: false);

  static Checked<StripeCharge> _read(ObjectReader reader) {
    final id = reader.required('id', const TextRule(minLength: 1));
    final amountRefunded = reader.required('amount_refunded', const Integer(min: 0));
    final refunds = reader.withDefault<List<String>>('refunds', const ObjectRule(_refundIds, strict: false), const []);
    return reader.build(
      () => StripeCharge(id: id.value, amountRefunded: amountRefunded.value, refundIds: refunds.value),
    );
  }

  static Checked<List<String>> _refundIds(ObjectReader reader) {
    final data = reader.withDefault<List<String>>('data', const Many(ObjectRule(_refundId, strict: false)), const []);
    return reader.build(() => data.value);
  }

  static Checked<String> _refundId(ObjectReader reader) {
    final id = reader.required('id', const TextRule(minLength: 1));
    return reader.build(() => id.value);
  }

  /// The charge as Data.
  Map<String, Object?> toData() => {
    'id': id,
    'object': 'charge',
    'amount_refunded': amountRefunded,
    'refunds': {
      'object': 'list',
      'data': [
        for (final refund in refundIds) {'id': refund, 'object': 'refund'},
      ],
    },
  };
}

/// The event `payment_intent.succeeded`: a payment is complete.
final class PaymentIntentSucceeded extends IncomingStripeEvent {
  /// Makes the event.
  const PaymentIntentSucceeded({required super.id, required super.created, required this.paymentIntent});

  /// The type of the event.
  static const eventType = 'payment_intent.succeeded';

  /// The payment intent that succeeded.
  final StripePaymentIntent paymentIntent;

  @override
  String get type => eventType;

  static Checked<IncomingStripeEvent> _read(ObjectReader reader) => IncomingStripeEvent._event(
    reader,
    StripePaymentIntent.schema,
    (id, created, object) =>
        PaymentIntentSucceeded(id: id, created: created, paymentIntent: object! as StripePaymentIntent),
  );

  @override
  Map<String, Object?> toData() => _data(paymentIntent.toData());
}

/// The event `charge.refunded`: a charge has one or more refunds.
final class ChargeRefunded extends IncomingStripeEvent {
  /// Makes the event.
  const ChargeRefunded({required super.id, required super.created, required this.charge});

  /// The type of the event.
  static const eventType = 'charge.refunded';

  /// The charge that has the refunds.
  final StripeCharge charge;

  @override
  String get type => eventType;

  static Checked<IncomingStripeEvent> _read(ObjectReader reader) => IncomingStripeEvent._event(
    reader,
    StripeCharge.schema,
    (id, created, object) => ChargeRefunded(id: id, created: created, charge: object! as StripeCharge),
  );

  @override
  Map<String, Object?> toData() => _data(charge.toData());
}

/// An event with a type that the contract does not know. Log it, and do not process it.
final class UnknownStripeEvent extends IncomingStripeEvent {
  /// Makes the event of the [type] with the full object [data].
  UnknownStripeEvent(this.type, this.data)
    : super(id: '${data['id'] ?? ''}', created: IncomingStripeEvent._time(_int(data['created'])));

  @override
  final String type;

  /// The full object of the event.
  final Map<String, Object?> data;

  @override
  Map<String, Object?> toData() => data;
}

/// An event with a known type that does not parse. Stripe changed a field that the app needs, so write an error to
/// the log.
final class UnreadableStripeEvent extends IncomingStripeEvent {
  /// Makes the event of the [type] with the full object [data] and the [issues] of its variant.
  UnreadableStripeEvent(this.type, this.data, this.issues)
    : super(id: '${data['id'] ?? ''}', created: IncomingStripeEvent._time(_int(data['created'])));

  @override
  final String type;

  /// The full object of the event.
  final Map<String, Object?> data;

  /// Why the variant did not parse.
  final Issues issues;

  @override
  Map<String, Object?> toData() => data;
}

int _int(Object? value) => value is int ? value : 0;

/// The largest number of seconds from the epoch that a `DateTime` can hold.
const _maxEpochSeconds = 8640000000000;
