/// The preset and the event contracts of Stripe.
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:crypto/crypto.dart';

import 'webhook_authenticator.dart';

part 'stripe_events.dart';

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

/// The largest number of seconds from the epoch that a `DateTime` can hold.
const _maxEpochSeconds = 8640000000000;
