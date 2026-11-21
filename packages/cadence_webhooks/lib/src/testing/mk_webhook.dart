/// A test helper that signs webhook deliveries as a provider does.
library;

import 'dart:convert';

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:crypto/crypto.dart';

import '../standard_webhooks.dart';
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

  /// Makes the signer of a sender that signs as Standard Webhooks. The default [provider] is `standard`, and the
  /// default [path] is `/webhooks/<provider>`.
  ///
  /// The `webhook-id` comes from the SHA-256 of the body. Thus a delivery of the same body again is a retry of the
  /// same message, and [withNewId] gives a new message.
  factory MkWebhook.standard({String provider, String secret, String? path, Clock clock}) = _MkStandardWebhook;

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

final class _MkStandardWebhook extends MkWebhook {
  _MkStandardWebhook({
    super.provider = 'standard',
    super.secret = 'whsec_dGVzdCBzaWduaW5nIGtleSBvZiBjYWRlbmNl',
    String? path,
    super.clock = const Clock.system(),
  }) : super(path: path ?? '/webhooks/$provider');

  @override
  bool get signsTime => true;

  @override
  Map<String, String> signatureHeaders(List<int> body, {required String secret, required DateTime at}) {
    // A retry of a message has the same id. Thus the id comes from the body, and a new body gives a new id.
    final id = 'msg_${sha256.convert(body).toString().substring(0, 24)}';
    return switch (StandardWebhookSigner.of([secret])) {
      Pass(value: final signer) => signer.headers(id: id, at: at, body: body),
      // A secret that is not correct gives a signature that no receiver accepts.
      Fail() => {
        'webhook-id': id,
        'webhook-timestamp': '${at.millisecondsSinceEpoch ~/ 1000}',
        'webhook-signature': 'v1,',
      },
    };
  }

  @override
  Map<String, Object?> withNewId(Map<String, Object?> event) => {...event, 'id': 'evt_mk_${++_ids}'};

  @override
  Map<String, Object?> withUnknownType(Map<String, Object?> event) => {...event, 'type': 'mk.unknown_type'};
}
