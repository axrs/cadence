/// Example events of Stripe.
library;

/// Example events of Stripe, in the form that Stripe sends. The tests and `cadence webhook send` use them.
abstract final class StripeSamples {
  /// The types that have an example.
  static const types = ['payment_intent.succeeded', 'charge.refunded'];

  /// The time of each example, as seconds since the epoch: 2026-12-08T12:00:00Z.
  static const created = 1796731200;

  /// Gives the example of the event [type], with the event [id]. Gives `null` if there is no example of the type.
  static Map<String, Object?>? of(String type, {String id = 'evt_test_1'}) => switch (type) {
    'payment_intent.succeeded' => paymentIntentSucceeded(id: id),
    'charge.refunded' => chargeRefunded(id: id),
    _ => null,
  };

  /// The event `payment_intent.succeeded` of the payment of the order [orderId].
  static Map<String, Object?> paymentIntentSucceeded({
    String id = 'evt_test_1',
    String orderId = 'ord_1',
    int amount = 1999,
    String currency = 'aud',
  }) => _event(id, 'payment_intent.succeeded', {
    'id': 'pi_test_1',
    'object': 'payment_intent',
    'amount': amount,
    'currency': currency,
    'metadata': {'orderId': orderId},
    'status': 'succeeded',
  });

  /// The event `charge.refunded` of a charge with the refunds [refundIds].
  static Map<String, Object?> chargeRefunded({
    String id = 'evt_test_1',
    List<String> refundIds = const ['re_test_1'],
    int amountRefunded = 500,
  }) => _event(id, 'charge.refunded', {
    'id': 'ch_test_1',
    'object': 'charge',
    'amount_refunded': amountRefunded,
    'refunds': {
      'object': 'list',
      'data': [
        for (final refund in refundIds) {'id': refund, 'object': 'refund'},
      ],
    },
  });

  static Map<String, Object?> _event(String id, String type, Map<String, Object?> object) => {
    'id': id,
    'object': 'event',
    'api_version': '2026-01-28',
    'created': created,
    'livemode': false,
    'type': type,
    'data': {'object': object},
  };
}
