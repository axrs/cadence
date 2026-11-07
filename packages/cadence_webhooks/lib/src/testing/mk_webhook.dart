/// A test helper that signs webhook deliveries as a provider does.
library;

import 'dart:convert';

import 'package:cadence/cadence.dart';
import 'package:cadence_test/cadence_test.dart';

import '../stripe.dart';

var _ids = 0;

/// Signs webhook deliveries in the same way as a provider. A test that passes with it also passes with the real
/// provider.
///
/// ```dart
/// final stripe = MkWebhook.stripe(secret: 'whsec_test_signing_key', clock: app.clock);
/// final res = await app.send(stripe.sign(StripeSamples.paymentIntentSucceeded(orderId: 'ord_1')));
/// ```
abstract base class MkWebhook {
  /// Makes the signer of the [provider], with the [secret], for the route at [path].
  MkWebhook({required this.provider, required this.secret, required this.path, required this.clock});

  /// Makes the signer of Stripe. The default [path] is `/webhooks/stripe`.
  factory MkWebhook.stripe({String secret, String path, Clock clock}) = _MkStripeWebhook;

  /// The name of the provider, for example `stripe`.
  final String provider;

  /// The secret that signs each delivery.
  final String secret;

  /// The path of the webhook route.
  final String path;

  /// The clock that gives the time of each signature.
  final Clock clock;

  /// Whether the signature has a time. If it is `false`, a convention check does not send an old signature.
  bool get signsTime;

  /// Gives the headers of the signature of the [body], with the [secret], at the time [at].
  Map<String, String> signatureHeaders(List<int> body, {required String secret, required DateTime at});

  /// Gives the [event] with a new event id. Thus a delivery of it is not a duplicate.
  Map<String, Object?> withNewId(Map<String, Object?> event);

  /// Gives the [event] with a type that no contract knows.
  Map<String, Object?> withUnknownType(Map<String, Object?> event);

  /// Gives a `POST` of the [event] as JSON, with the signature of the provider.
  ///
  /// The default [secret] is the secret of this signer, and the default time [at] is the time of [clock].
  MkRequest sign(Object? event, {String? path, String? secret, DateTime? at}) {
    final body = utf8.encode(jsonEncode(event));
    var request = MkRequest.post(path ?? this.path).raw(body).contentType('application/json');
    final headers = signatureHeaders(body, secret: secret ?? this.secret, at: at ?? clock.now());
    for (final MapEntry(:key, :value) in headers.entries) {
      request = request.header(key, value);
    }
    return request;
  }

  @override
  String toString() => 'MkWebhook($provider)';
}

final class _MkStripeWebhook extends MkWebhook {
  _MkStripeWebhook({
    super.secret = 'whsec_test_signing_key',
    super.path = '/webhooks/stripe',
    super.clock = const Clock.system(),
  }) : super(provider: 'stripe');

  @override
  bool get signsTime => true;

  @override
  Map<String, String> signatureHeaders(List<int> body, {required String secret, required DateTime at}) => {
    'stripe-signature': StripeWebhookAuthenticator.signatureHeader(secret, body, at),
  };

  @override
  Map<String, Object?> withNewId(Map<String, Object?> event) => {...event, 'id': 'evt_mk_${++_ids}'};

  @override
  Map<String, Object?> withUnknownType(Map<String, Object?> event) => {...event, 'type': 'mk.unknown_type'};
}
