/// The authenticator of a webhook: a request that a provider signed with a shared secret.
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:crypto/crypto.dart';

import 'stripe.dart';

/// The signature of a webhook request, as the provider sent it.
final class WebhookSignature {
  /// Makes the signature of the bytes [payload].
  ///
  /// The [signatures] are the values that the provider sent. One value must be the HMAC-SHA256 of the [payload] with
  /// a secret. A provider can send more than one value, for example during a change of its secret. The [signedAt]
  /// is the time that the provider signed, if the scheme has one. The [deliveryId] is the id of the delivery, if the
  /// scheme has one.
  const WebhookSignature({required this.payload, required this.signatures, this.signedAt, this.deliveryId});

  /// The bytes that the provider signed, for example `"$timestamp.$body"`.
  final List<int> payload;

  /// The signatures that the provider sent.
  final List<List<int>> signatures;

  /// The time that the provider signed, or `null` if the scheme has no time.
  final DateTime? signedAt;

  /// The id of the delivery, or `null` if the scheme has no id.
  final String? deliveryId;
}

/// Gives the [WebhookSignature] of a [request] with the raw [body], or `null` if the signature is not correct in its
/// form.
typedef ReadSignature = WebhookSignature? Function(RawRequest request, Uint8List body);

/// Verifies the signature of a webhook request before the engine parses it.
///
/// The authenticator does these steps, in this sequence:
///
/// 1. If the request has no header [scheme], it gives `Refused` with `AuthenticationRequired`.
/// 2. It reads the raw bytes of the body, never the decoded Data. If the body is larger than [maxBodyBytes], it gives
///    `Refused` with `PayloadTooLarge`. Thus a large body does not cost the time of an HMAC.
/// 3. It reads the signature with [signatureOf]. If the signature is not correct in its form, it gives `Refused`
///    with `AuthenticationInvalid('signature')`.
/// 4. If [tolerance] is not `null`, the signed time must be in the tolerance of [clock], before or after. Else it
///    gives `Refused` with `AuthenticationInvalid('timestamp')`.
/// 5. It compares the HMAC-SHA256 of the payload with each secret and each signature, in constant time. If no pair
///    agrees, it gives `Refused` with `AuthenticationInvalid('signature')`.
///
/// A valid request gives the identity `webhook:<provider>` with the credential kind `webhook`. The claims have
/// `signedAt` and `deliveryId`, if the scheme has them. The secrets come from the dependencies, newest first. Thus
/// you can add a new secret before the provider uses it, and remove the old secret after.
///
/// Give the authenticator to the route of the webhook only. A user token must not authenticate a webhook route, and
/// a webhook signature must not authenticate a user route.
abstract base class WebhookAuthenticator<D> implements Authenticator<D> {
  /// Makes the authenticator of the [provider].
  WebhookAuthenticator({
    required this.provider,
    required this.scheme,
    required this.secrets,
    this.tolerance,
    this.clock = const Clock.system(),
    this.maxBodyBytes = defaultMaxBodyBytes,
  });

  /// Makes an authenticator for a provider with no preset.
  ///
  /// The header [scheme] tells if a request has a signature. The [signature] function reads the signature from the
  /// request and the raw body. The [key] function changes a secret into the bytes of the HMAC key. The default is the
  /// UTF-8 bytes of the secret.
  factory WebhookAuthenticator.hmac({
    required String provider,
    required String scheme,
    required List<String> Function(D dependencies) secrets,
    required ReadSignature signature,
    List<int> Function(String secret)? key,
    Duration? tolerance,
    Clock clock,
    int maxBodyBytes,
  }) = _HmacWebhookAuthenticator<D>;

  /// Makes the authenticator of Stripe webhooks. See [StripeWebhookAuthenticator].
  factory WebhookAuthenticator.stripe({
    required List<String> Function(D dependencies) secrets,
    Duration? tolerance,
    Clock clock,
    int maxBodyBytes,
  }) = StripeWebhookAuthenticator<D>;

  /// The default limit of the body: 512 KiB.
  static const defaultMaxBodyBytes = 512 * 1024;

  /// The name of the provider, for example `stripe`. The subject of the identity is `webhook:<provider>`.
  final String provider;

  /// The name of the header of the signature, in lower case, for example `stripe-signature`.
  final String scheme;

  /// Gives the secrets from the dependencies, newest first.
  final List<String> Function(D dependencies) secrets;

  /// The maximum difference between the signed time and the time of [clock], or `null` if the scheme has no time.
  final Duration? tolerance;

  /// The clock that the freshness check uses.
  final Clock clock;

  /// The maximum number of bytes of the body. Make it the same as the limit of the route, or smaller.
  final int maxBodyBytes;

  /// Gives the signature of the [request] with the raw [body], or `null` if the signature is not correct in its
  /// form.
  WebhookSignature? signatureOf(RawRequest request, Uint8List body);

  /// Changes a [secret] into the bytes of the HMAC key. The default is the UTF-8 bytes of the secret.
  List<int> keyOf(String secret) => utf8.encode(secret);

  @override
  Future<AuthOutcome> authenticate(RawRequest request, D dependencies) async {
    if (request.header(scheme) == null) {
      return Refused(Issues.single(AuthenticationRequired(scheme: scheme)));
    }
    final Uint8List body;
    switch (await request.body.bytes(limit: maxBodyBytes)) {
      case Fail(:final issues):
        return Refused(issues);
      case Pass(:final value):
        body = value;
    }
    final signature = signatureOf(request, body);
    if (signature == null || signature.signatures.isEmpty) return _invalid('signature');
    if (tolerance case final tolerance?) {
      final signedAt = signature.signedAt;
      if (signedAt == null || clock.now().difference(signedAt).abs() > tolerance) return _invalid('timestamp');
    }
    if (!_verifies(signature, secrets(dependencies))) return _invalid('signature');
    return Authenticated(
      Identity(
        subject: 'webhook:$provider',
        issuer: provider,
        kind: CredentialKind.webhook,
        claims: {
          if (signature.signedAt case final signedAt?) 'signedAt': signedAt.toUtc().toIso8601String(),
          'deliveryId': ?signature.deliveryId,
        },
      ),
    );
  }

  /// Gives `true` if the HMAC of one secret agrees with one signature. Each comparison takes the same time.
  bool _verifies(WebhookSignature signature, List<String> secrets) {
    var found = false;
    for (final secret in secrets) {
      final mac = Hmac(sha256, keyOf(secret)).convert(signature.payload).bytes;
      for (final candidate in signature.signatures) {
        // Do not stop at the first match. The time must not tell which secret agrees.
        if (constantTimeEquals(mac, candidate)) found = true;
      }
    }
    return found;
  }

  static AuthOutcome _invalid(String reason) => Refused(Issues.single(AuthenticationInvalid(reason)));

  @override
  String toString() => 'WebhookAuthenticator($provider)';
}

final class _HmacWebhookAuthenticator<D> extends WebhookAuthenticator<D> {
  _HmacWebhookAuthenticator({
    required super.provider,
    required super.scheme,
    required super.secrets,
    required ReadSignature signature,
    List<int> Function(String secret)? key,
    super.tolerance,
    super.clock,
    super.maxBodyBytes,
  }) : _signature = signature,
       _key = key;

  final ReadSignature _signature;
  final List<int> Function(String secret)? _key;

  @override
  WebhookSignature? signatureOf(RawRequest request, Uint8List body) => _signature(request, body);

  @override
  List<int> keyOf(String secret) => _key?.call(secret) ?? super.keyOf(secret);
}

/// Gives `true` if [a] and [b] have the same bytes. The time depends only on the lengths.
bool constantTimeEquals(List<int> a, List<int> b) {
  var difference = a.length ^ b.length;
  for (var i = 0; i < a.length; i++) {
    difference |= a[i] ^ (i < b.length ? b[i] : 0);
  }
  return difference == 0;
}

/// Gives the bytes of the hexadecimal text [text], or an empty list if the text is not hexadecimal.
List<int> hexBytes(String text) {
  if (text.length.isOdd || !RegExp(r'^[0-9a-fA-F]*$').hasMatch(text)) return const [];
  return [for (var i = 0; i < text.length; i += 2) int.parse(text.substring(i, i + 2), radix: 16)];
}
