/// The authenticator of a webhook: a request that a provider signed with a shared secret.
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:crypto/crypto.dart';

import 'standard_webhooks.dart';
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
///    agrees, it gives `Refused` with `AuthenticationInvalid('signature')`. It ignores each secret whose key has
///    fewer than [minSecretBytes] bytes. If no secret is left, it gives `Refused` with `Unavailable` (`503`).
/// 6. If [replay] is not `null`, it records the signed payload in the log of the window. If the log has the same
///    payload already, it gives `Refused` with `AuthenticationInvalid('replay')`.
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
    this.replay,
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
    required List<String> Function(D deps) secrets,
    required ReadSignature signature,
    List<int> Function(String secret)? key,
    Duration? tolerance,
    ReplayWindow? replay,
    Clock clock,
    int maxBodyBytes,
  }) = _HmacWebhookAuthenticator<D>;

  /// Makes the authenticator of Stripe webhooks. See [StripeWebhookAuthenticator].
  factory WebhookAuthenticator.stripe({
    required List<String> Function(D deps) secrets,
    Duration? tolerance,
    ReplayWindow? replay,
    Clock clock,
    int maxBodyBytes,
  }) = StripeWebhookAuthenticator<D>;

  /// Makes the authenticator of webhooks that the sender [provider] signs as Standard Webhooks. See
  /// [StandardWebhookAuthenticator].
  factory WebhookAuthenticator.standard({
    required String provider,
    required List<String> Function(D deps) secrets,
    Duration? tolerance,
    ReplayWindow? replay,
    Clock clock,
    int maxBodyBytes,
  }) = StandardWebhookAuthenticator<D>;

  /// The minimum number of bytes in the HMAC key of a secret: 16.
  ///
  /// The authenticator ignores a shorter secret. An empty secret is known to all persons, so a caller could sign a
  /// webhook with it. This occurs, for example, if a variable of the environment exists but has no value.
  static const minSecretBytes = 16;

  /// The default limit of the body: 512 KiB.
  static const defaultMaxBodyBytes = 512 * 1024;

  /// The name of the provider, for example `stripe`. The subject of the identity is `webhook:<provider>`.
  final String provider;

  /// The name of the header of the signature, in lower case, for example `stripe-signature`.
  final String scheme;

  /// Gives the secrets from the dependencies, newest first.
  final List<String> Function(D deps) secrets;

  /// The maximum difference between the signed time and the time of [clock], or `null` if the scheme has no time.
  final Duration? tolerance;

  /// The window in which the authenticator refuses a copy of a delivery, or `null` if it accepts copies.
  final ReplayWindow? replay;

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
  Future<AuthOutcome> authenticate(RawRequest request, D deps) async {
    if (request.header(scheme) == null) {
      return Refused(Issues.single(AuthenticationRequired(scheme: scheme)));
    }
    return switch (await request.body.bytes(limit: maxBodyBytes)) {
      Fail(:final issues) => Refused(issues),
      Pass(value: final body) => await _checked(deps, request, body),
    };
  }

  /// Checks the signature of the [request] and its [body] with the secrets of the [deps].
  Future<AuthOutcome> _checked(D deps, RawRequest request, Uint8List body) async {
    final keys = [
      for (final secret in secrets(deps))
        if (keyOf(secret) case final key when key.length >= minSecretBytes) key,
    ];
    if (keys.isEmpty) return Refused(Issues.single(const Unavailable()));
    final signature = signatureOf(request, body);
    if (signature == null || signature.signatures.isEmpty) return _invalid('signature');
    if (_isLate(signature)) return _invalid('timestamp');
    if (!_verifies(keys, signature)) return _invalid('signature');
    if (await _replayed(signature) case final refused?) return refused;
    return Authenticated(_identityOf(signature));
  }

  /// `true` if the time of the [signature] is not in the [tolerance] of the clock.
  bool _isLate(WebhookSignature signature) {
    if (tolerance case final tolerance?) {
      final signedAt = signature.signedAt;
      return signedAt == null || clock.now().difference(signedAt).abs() > tolerance;
    }
    return false;
  }

  /// Gives a `Refused` if the [replay] window saw the [signature] before, or cannot tell. Else gives `null`.
  Future<AuthOutcome?> _replayed(WebhookSignature signature) async {
    if (replay case final window?) {
      final key = '$provider:${_digest(signature.payload)}';
      final first = await window._first(key, clock.now(), signedAt: signature.signedAt, tolerance: tolerance);
      if (first case Fail(:final issues)) return Refused(issues);
      if (first case Pass(value: false)) return _invalid('replay');
    }
    return null;
  }

  /// Gives the identity of the provider of the [signature].
  Identity _identityOf(WebhookSignature signature) => Identity(
    subject: 'webhook:$provider',
    issuer: provider,
    kind: .webhook,
    claims: {
      'signedAt': ?signature.signedAt?.toUtc().toIso8601String(),
      'deliveryId': ?signature.deliveryId,
    },
  );

  /// Gives `true` if the HMAC of one key agrees with one signature. Each comparison takes the same time.
  bool _verifies(List<List<int>> keys, WebhookSignature signature) {
    var found = false;
    for (final key in keys) {
      final mac = Hmac(sha256, key).convert(signature.payload).bytes;
      for (final candidate in signature.signatures) {
        // Do not stop at the first match. The time must not tell which secret agrees.
        if (constantTimeEquals(mac, candidate)) found = true;
      }
    }
    return found;
  }

  /// Gives the SHA-256 of the [payload] as hexadecimal text. The log keeps the digest, not the body.
  static String _digest(List<int> payload) => sha256.convert(payload).toString();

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
    super.replay,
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

/// The window in which a [WebhookAuthenticator] refuses a copy of a delivery that it accepted.
///
/// A copy is a request with the same signed payload. An attacker can make a copy of a delivery from a log or a proxy,
/// and send it again. The signature of the copy is correct, so only the window can refuse it.
///
/// The authenticator records the SHA-256 of each signed payload that it accepts, for the [duration]. If the scheme
/// signs a time, the window also keeps the payload until the tolerance of the signed time ends, plus one second. Then
/// the tolerance refuses an older copy, and the window refuses a newer copy, also if the clock of the provider is
/// ahead.
///
/// A provider that retries a delivery with the same signed payload also gets a refusal in the window. Stripe signs
/// each retry again with a new time, so its retries pass. A provider can send the same bytes again. For such a
/// provider, make the [duration] shorter than its first retry. Or use idempotency on the id of the delivery.
///
/// The default [log] is in the memory of the process. If the app runs in more than one process, give a log that
/// the processes share.
final class ReplayWindow {
  /// Makes a window of the [duration], with the [log]. The default log is a new [InMemoryDeliveryLog].
  ReplayWindow(this.duration, {DeliveryLog? log}) : log = log ?? InMemoryDeliveryLog();

  /// The time that the log keeps a delivery.
  final Duration duration;

  /// The log of the deliveries in the window.
  final DeliveryLog log;

  /// Records the [key] at the time [now]. Gives `true` if the log did not have the [key].
  ///
  /// The log keeps the [key] for the [duration]. If [signedAt] and [tolerance] have values, the log keeps the [key]
  /// at a minimum until the tolerance of [signedAt] ends, plus one second. A copy after that time fails the tolerance.
  Future<Checked<bool>> _first(String key, DateTime now, {DateTime? signedAt, Duration? tolerance}) {
    final kept = now.add(duration);
    final end = switch ((signedAt, tolerance)) {
      (final signed?, final limit?) => signed.add(limit).add(const Duration(seconds: 1)),
      _ => null,
    };
    final expiresAt = end != null && end.isAfter(kept) ? end : kept;
    return log.record(key, now: now, expiresAt: expiresAt);
  }

  @override
  String toString() => 'ReplayWindow($duration)';
}

/// The log of the deliveries that a [ReplayWindow] accepted.
///
/// If the app runs in more than one process, give a log that the processes share. Redis and DynamoDB are examples.
/// The method [record] must record the key and examine it in one atomic step. Else two copies that arrive at the
/// same time can both pass.
abstract interface class DeliveryLog {
  /// Records the [key] until [expiresAt], at the time [now].
  ///
  /// Gives `Pass(true)` if the log did not have the [key], or had it only until a time before [now]. Gives
  /// `Pass(false)` if the log has the [key] already. If the log cannot record the key, gives a `Fail`, and the
  /// authenticator refuses the request. This method does not throw.
  Future<Checked<bool>> record(String key, {required DateTime now, required DateTime expiresAt});
}

/// A [DeliveryLog] in the memory of the process.
///
/// The log removes the keys that expired after each 256 calls of [record]. Only a delivery with a correct signature
/// goes into the log, so a caller with no secret cannot fill it.
final class InMemoryDeliveryLog implements DeliveryLog {
  /// Makes an empty log.
  InMemoryDeliveryLog();

  final Map<String, DateTime> _expiries = {};
  var _calls = 0;

  /// The number of keys in the log, also keys that expired and are not removed yet.
  int get size => _expiries.length;

  @override
  Future<Checked<bool>> record(String key, {required DateTime now, required DateTime expiresAt}) async {
    if (++_calls % _sweepEvery == 0) _expiries.removeWhere((_, expiry) => !expiry.isAfter(now));
    final expiry = _expiries[key];
    if (expiry != null && expiry.isAfter(now)) return const Pass(false);
    _expiries[key] = expiresAt;
    return const Pass(true);
  }

  static const _sweepEvery = 256;

  @override
  String toString() => 'InMemoryDeliveryLog($size keys)';
}

/// A text of hexadecimal digits only.
final _hexadecimal = RegExp(r'^[0-9a-fA-F]*$');

/// Gives the bytes of the hexadecimal text [text], or an empty list if the text is not hexadecimal.
List<int> hexBytes(String text) {
  if (text.length.isOdd || !_hexadecimal.hasMatch(text)) return const [];
  return [for (var i = 0; i < text.length; i += 2) int.parse(text.substring(i, i + 2), radix: 16)];
}
