/// What an endpoint declares about idempotency keys.
library;

import 'request/request_contract.dart';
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

/// The rule that gives the subject part of the scope of an idempotency key.
///
/// The store finds a key only in its scope: the subject, the endpoint and the key. Thus two callers with the same
/// key do not see the responses of the other caller.
final class IdempotencyScope {
  /// The subject is the subject of the authenticated caller. This is the default.
  ///
  /// Do not use this rule on an endpoint that an anonymous caller can call. An anonymous caller has no subject, so
  /// `App.build` fails.
  const IdempotencyScope.bySubject() : _subject = null, name = 'subject';

  /// The [subject] function gives the subject from the parsed parts of the request, for example an API client id.
  ///
  /// Use this rule on an endpoint with `Authentication.none` or `Authentication.optional`. The [name] tells what the
  /// subject is, for example `client_id`.
  const IdempotencyScope.by(String Function(RequestParts parts) subject, {required this.name}) : _subject = subject;

  final String Function(RequestParts parts)? _subject;

  /// What the subject is, for example `subject` or `client_id`.
  final String name;

  /// Whether the subject comes from the authenticated caller.
  bool get usesCaller => _subject == null;

  /// Gives the subject of a request from its [parts], or `null` if the subject comes from the caller.
  String? subjectOf(RequestParts parts) => _subject?.call(parts);

  @override
  String toString() => 'IdempotencyScope($name)';
}

/// What an endpoint declares about idempotency keys.
///
/// A `POST` or a `PATCH` endpoint must declare one, because these methods are not idempotent. Use
/// [Idempotency.notApplicable] with a reason if the endpoint does not need a key.
final class Idempotency {
  /// A request must have a key in the header [header]. The engine keeps the response for [retention].
  ///
  /// The [scope] gives the subject part of the scope of each key. The default is the subject of the caller.
  const Idempotency.required({
    this.header = defaultHeader,
    this.retention = defaultRetention,
    this.scope = const IdempotencyScope.bySubject(),
  }) : mode = IdempotencyMode.required,
       reason = null;

  /// A request can have a key in the header [header]. The engine keeps the response for [retention].
  ///
  /// The [scope] gives the subject part of the scope of each key. The default is the subject of the caller.
  const Idempotency.optional({
    this.header = defaultHeader,
    this.retention = defaultRetention,
    this.scope = const IdempotencyScope.bySubject(),
  }) : mode = IdempotencyMode.optional,
       reason = null;

  /// The endpoint does not use keys, for the [reason]. The reason is in OpenAPI and in reviews.
  const Idempotency.notApplicable({required String this.reason})
    : mode = IdempotencyMode.notApplicable,
      header = defaultHeader,
      retention = Duration.zero,
      scope = const IdempotencyScope.bySubject();

  const Idempotency._none()
    : mode = IdempotencyMode.none,
      header = defaultHeader,
      retention = Duration.zero,
      scope = const IdempotencyScope.bySubject(),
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

  /// The rule that gives the subject part of the scope of each key.
  final IdempotencyScope scope;

  /// Whether the engine checks the key of a request, if the request has one.
  bool get usesKeys => mode == IdempotencyMode.required || mode == IdempotencyMode.optional;

  @override
  String toString() => switch (mode) {
    IdempotencyMode.none => 'Idempotency.none',
    IdempotencyMode.notApplicable => 'Idempotency.notApplicable($reason)',
    _ when scope.usesCaller => 'Idempotency.${mode.name}($header, $retention)',
    _ => 'Idempotency.${mode.name}($header, $retention, by ${scope.name})',
  };
}
