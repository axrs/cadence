/// Standard Webhooks: the signature of a webhook that an app sends, and the authenticator that verifies it.
///
/// See https://www.standardwebhooks.com. A delivery has three headers:
///
/// - `webhook-id`: the id of the message. A retry of the message has the same id.
/// - `webhook-timestamp`: the time of the signature, in seconds from the epoch.
/// - `webhook-signature`: one or more values `v1,<base64>`, with a space between them.
///
/// The signed content is `"$id.$timestamp.$body"`. The secret has the form `whsec_<base64>`. The HMAC key is the
/// bytes of the base64 text.
library;

import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:crypto/crypto.dart';

import 'webhook_authenticator.dart';

/// The prefix of a Standard Webhooks secret.
const _prefix = 'whsec_';

/// Gives the HMAC key of a Standard Webhooks [secret], or `null` if the secret is not correct in its form.
List<int>? _keyOf(String secret) {
  if (!secret.startsWith(_prefix)) return null;
  try {
    return base64.decode(secret.substring(_prefix.length));
  } on FormatException {
    return null;
  }
}

/// Signs the webhooks that an app sends, as Standard Webhooks.
///
/// During a change of the secret, give the new secret and the old secret. Then each delivery has two signatures, and
/// a receiver with either secret accepts it.
final class StandardWebhookSigner {
  const StandardWebhookSigner._(this._keys);

  /// Makes the signer of the [secrets], newest first.
  ///
  /// Each secret must have the form `whsec_<base64>`, with a key of 16 bytes or more. If a secret is not correct,
  /// gives a `Fail` with an issue at its index, for each bad secret. The issue does not show the secret.
  static Checked<StandardWebhookSigner> of(List<String> secrets) {
    final keys = <List<int>>[];
    final issues = <Issue>[];
    if (secrets.isEmpty) issues.add(Issue(const Required(), at: IssuePath.root / 'secrets'));
    for (final (index, secret) in secrets.indexed) {
      switch (_keyOf(secret)) {
        case final key? when key.length >= WebhookAuthenticator.minSecretBytes:
          keys.add(key);
        case _:
          issues.add(
            Issue(
              const InvalidFormat(Format.pattern('webhook secret')),
              at: IssuePath.root / 'secrets' / index,
              hint: const Because('A secret is whsec_ and the base64 text of a key of 16 bytes or more.'),
            ),
          );
      }
    }
    if (Issues.tryOf(issues) case final found?) return Fail(found);
    return Pass(StandardWebhookSigner._(keys));
  }

  /// Gives a new secret: `whsec_` and the base64 text of 24 random bytes from a secure source.
  static String newSecret({Random? random}) {
    final source = random ?? Random.secure();
    return '$_prefix${base64.encode([for (var i = 0; i < 24; i++) source.nextInt(256)])}';
  }

  final List<List<int>> _keys;

  /// Gives the headers of a delivery of the message [id] with the [body], signed at the time [at].
  ///
  /// The `webhook-signature` header has one value for each secret, in the sequence of the secrets.
  Map<String, String> headers({required String id, required DateTime at, required List<int> body}) {
    final timestamp = at.millisecondsSinceEpoch ~/ Duration.millisecondsPerSecond;
    final content = [...utf8.encode('$id.$timestamp.'), ...body];
    return {
      'webhook-id': id,
      'webhook-timestamp': '$timestamp',
      'webhook-signature': [
        for (final key in _keys) 'v1,${base64.encode(Hmac(sha256, key).convert(content).bytes)}',
      ].join(' '),
    };
  }

  @override
  String toString() => 'StandardWebhookSigner(${_keys.length} secrets)';
}

/// The authenticator of webhooks that a sender signs as Standard Webhooks.
///
/// The [provider] is the name of the sender, for example `acme`. The subject of the identity is
/// `webhook:<provider>`, and its claim `deliveryId` is the `webhook-id`. The default tolerance is 300 seconds. A
/// secret that is not `whsec_<base64>` is ignored.
final class StandardWebhookAuthenticator<D> extends WebhookAuthenticator<D> {
  /// Makes the authenticator. The [secrets] are the signing secrets of the sender, newest first.
  StandardWebhookAuthenticator({
    required super.provider,
    required super.secrets,
    super.tolerance = const Duration(seconds: 300),
    super.replay,
    super.clock,
    super.maxBodyBytes,
  }) : super(scheme: 'webhook-signature');

  /// The idempotency of a Standard Webhooks route: the key is the `webhook-id`, and the engine keeps each response
  /// for 7 days.
  ///
  /// A retry of a message has the same id. Thus the handler does not run again for a retry.
  static const idempotency = Idempotency.required(
    key: IdempotencyKeySource.header('webhook-id'),
    retention: Duration(days: 7),
  );

  @override
  List<int> keyOf(String secret) => _keyOf(secret) ?? const [];

  @override
  WebhookSignature? signatureOf(RawRequest request, Uint8List body) {
    final id = request.header('webhook-id');
    final timestamp = int.tryParse(request.header('webhook-timestamp') ?? '');
    // A `DateTime` holds at most 8,640,000,000,000 seconds from the epoch. A larger time is not a time.
    if (id == null || id.isEmpty || id.contains('.') || timestamp == null || timestamp < 0) return null;
    if (timestamp > _maxEpochSeconds) return null;
    final signatures = _signaturesOf(request.header(scheme)!);
    if (signatures.isEmpty) return null;
    return WebhookSignature(
      payload: [...utf8.encode('$id.$timestamp.'), ...body],
      signatures: signatures,
      signedAt: DateTime.fromMillisecondsSinceEpoch(timestamp * Duration.millisecondsPerSecond, isUtc: true),
      deliveryId: id,
    );
  }

  /// Gives the bytes of each `v1` signature of the [header].
  static List<List<int>> _signaturesOf(String header) => [
    for (final value in header.split(' '))
      if (value.startsWith('v1,')) ?_decoded(value.substring(3)),
  ];

  /// Gives the bytes of the base64 [text], or `null` if it is not base64.
  static List<int>? _decoded(String text) {
    try {
      return base64.decode(text);
    } on FormatException {
      // A signature that is not base64 cannot match. Try the next signature.
      return null;
    }
  }
}

/// The largest number of seconds from the epoch that a `DateTime` can hold.
const _maxEpochSeconds = 8640000000000;
