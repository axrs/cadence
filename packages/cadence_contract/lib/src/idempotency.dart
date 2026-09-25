/// What an endpoint declares about idempotency keys.
library;

import 'rules/text_rule.dart';

/// The rules of an idempotency key.
abstract final class IdempotencyRules {
  /// A key: 16 to 255 printable ASCII characters. A shorter key can be the same as the key of an other client.
  ///
  /// Use a UUID version 4 or a ULID. An incoming contract that reads the key, for example for an audit row, uses
  /// this rule too.
  static const key = TextRule(
    minLength: 16,
    maxLength: 255,
    pattern: r'^[ -~]*$',
    patternName: 'idempotency_key',
    examples: ['8e03978e-40d5-43e8-bc93-6894a57f9324'],
  );
}

/// The kind of an [Idempotency] declaration.
enum IdempotencyMode {
  /// The endpoint does not accept a key.
  none,

  /// A request must have a key. A request without a key is `400`.
  required,

  /// A request can have a key. With a key, the engine protects the request. Without a key, the engine processes it
  /// once, as usual.
  optional,

  /// The endpoint does not use keys, and the reason is in the declaration.
  notApplicable,
}

/// What an endpoint declares about idempotency keys.
///
/// A `POST` or a `PATCH` endpoint must declare one, because these methods are not idempotent. Use
/// [Idempotency.notApplicable] with a reason if the endpoint does not need a key.
final class Idempotency {
  /// A request must have a key in the header [header]. The engine keeps the response for [retention].
  const Idempotency.required({this.header = defaultHeader, this.retention = defaultRetention})
    : mode = IdempotencyMode.required,
      reason = null;

  /// A request can have a key in the header [header]. The engine keeps the response for [retention].
  const Idempotency.optional({this.header = defaultHeader, this.retention = defaultRetention})
    : mode = IdempotencyMode.optional,
      reason = null;

  /// The endpoint does not use keys, for the [reason]. The reason is in OpenAPI and in reviews.
  const Idempotency.notApplicable({required String this.reason})
    : mode = IdempotencyMode.notApplicable,
      header = defaultHeader,
      retention = Duration.zero;

  const Idempotency._none()
    : mode = IdempotencyMode.none,
      header = defaultHeader,
      retention = Duration.zero,
      reason = null;

  /// The endpoint does not accept a key. This is the default for `GET`, `HEAD`, `PUT` and `DELETE`.
  static const none = Idempotency._none();

  /// The default header of the key.
  static const defaultHeader = 'idempotency-key';

  /// The default time that the engine keeps a response.
  static const defaultRetention = Duration(hours: 24);

  /// The kind of the declaration.
  final IdempotencyMode mode;

  /// The name of the header of the key, in lower case.
  final String header;

  /// The time that the engine keeps a response. It is zero if the endpoint does not use keys.
  final Duration retention;

  /// Why the endpoint does not use keys, or `null`.
  final String? reason;

  /// Whether the engine checks the key of a request, if the request has one.
  bool get usesKeys => mode == IdempotencyMode.required || mode == IdempotencyMode.optional;

  @override
  String toString() => switch (mode) {
    IdempotencyMode.none => 'Idempotency.none',
    IdempotencyMode.notApplicable => 'Idempotency.notApplicable($reason)',
    _ => 'Idempotency.${mode.name}($header, $retention)',
  };
}
