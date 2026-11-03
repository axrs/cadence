/// What an endpoint declares about idempotency keys.
library;

import 'issue_path.dart';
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

  /// A key that a provider gives, for example the id of a webhook event: 1 to 255 printable ASCII characters.
  ///
  /// The provider makes the ids, and the scope of the subject keeps them apart from the keys of other callers. Thus
  /// a short id is correct.
  static const providerKey = TextRule(
    minLength: 1,
    maxLength: 255,
    pattern: r'^[ -~]*$',
    patternName: 'provider_key',
    examples: ['evt_1NG8Du2eZvKYlo2CUI79vXWy'],
  );
}

/// Where the engine reads the idempotency key of a request.
sealed class IdempotencyKeySource {
  const IdempotencyKeySource();

  /// The key is the value of the header [name], a Structured Field string, with the rule `IdempotencyRules.key`.
  const factory IdempotencyKeySource.header(String name) = HeaderKeySource;

  /// The key is the text of the top-level [field] of the body, with the rule `IdempotencyRules.providerKey`.
  ///
  /// Use it for a webhook, where the key is the id of the event, for example `IdempotencyKeySource.body('id')`.
  const factory IdempotencyKeySource.body(String field) = BodyKeySource;

  /// The path of the key in an issue, for example `/header/idempotency-key` or `/body/id`.
  IssuePath get at;

  /// The text of the source of the key. Each subclass gives it.
  @override
  // The declaration tells DCM that each subclass gives a text. It is not a new implementation.
  // ignore: avoid-unnecessary-overrides
  String toString();
}

/// The key is in a header.
final class HeaderKeySource extends IdempotencyKeySource {
  /// Makes the source of the header [name].
  const HeaderKeySource(this.name);

  /// The name of the header.
  final String name;

  @override
  IssuePath get at => IssuePath.header / name.toLowerCase();

  @override
  String toString() => 'header ${name.toLowerCase()}';
}

/// The key is a top-level field of the body.
final class BodyKeySource extends IdempotencyKeySource {
  /// Makes the source of the body [field].
  const BodyKeySource(this.field);

  /// The name of the field.
  final String field;

  @override
  IssuePath get at => IssuePath.body / field;

  @override
  String toString() => 'body $field';
}

/// The kind of an [Idempotency] declaration.
enum IdempotencyMode {
  /// The endpoint does not accept a key.
  none,

  /// A request must have a key. A request without a key is `422`.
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
  /// The [scope] gives the subject part of the scope of each key. The default is the subject of the caller. If you
  /// give [key], the key comes from that source, and the engine does not read the header [header].
  const Idempotency.required({
    this.header = defaultHeader,
    this.retention = defaultRetention,
    this.scope = const IdempotencyScope.bySubject(),
    IdempotencyKeySource? key,
  }) : mode = IdempotencyMode.required,
       reason = null,
       _key = key;

  /// A request can have a key in the header [header]. The engine keeps the response for [retention].
  ///
  /// The [scope] gives the subject part of the scope of each key. The default is the subject of the caller. If you
  /// give [key], the key comes from that source, and the engine does not read the header [header].
  const Idempotency.optional({
    this.header = defaultHeader,
    this.retention = defaultRetention,
    this.scope = const IdempotencyScope.bySubject(),
    IdempotencyKeySource? key,
  }) : mode = IdempotencyMode.optional,
       reason = null,
       _key = key;

  /// The endpoint does not use keys, for the [reason]. The reason is in OpenAPI and in reviews.
  const Idempotency.notApplicable({required String this.reason})
    : mode = IdempotencyMode.notApplicable,
      header = defaultHeader,
      retention = Duration.zero,
      scope = const IdempotencyScope.bySubject(),
      _key = null;

  const Idempotency._none()
    : mode = IdempotencyMode.none,
      header = defaultHeader,
      retention = Duration.zero,
      scope = const IdempotencyScope.bySubject(),
      reason = null,
      _key = null;

  /// The endpoint does not accept a key. This is the default for `GET`, `HEAD`, `PUT` and `DELETE`.
  static const none = Idempotency._none();

  /// The default header of the key.
  static const defaultHeader = 'idempotency-key';

  /// The default time that the engine keeps a response.
  static const defaultRetention = Duration(hours: 24);

  /// The kind of the declaration.
  final IdempotencyMode mode;

  /// The name of the header of the key, in lower case. The engine reads it only if [key] is this header.
  final String header;

  final IdempotencyKeySource? _key;

  /// Where the engine reads the key. The default is the header [header].
  IdempotencyKeySource get key => _key ?? HeaderKeySource(header);

  /// The time that the engine keeps a response. It is zero if the endpoint does not use keys.
  final Duration retention;

  /// Why the endpoint does not use keys, or `null`.
  final String? reason;

  /// The rule that gives the subject part of the scope of each key.
  final IdempotencyScope scope;

  /// Whether the engine checks the key of a request, if the request has one.
  bool get usesKeys => mode == .required || mode == .optional;

  @override
  String toString() => switch (mode) {
    .none => 'Idempotency.none',
    .notApplicable => 'Idempotency.notApplicable(${reason ?? 'no reason'})',
    .required || .optional when scope.usesCaller => 'Idempotency.${mode.name}(${_source()}, $retention)',
    .required || .optional => 'Idempotency.${mode.name}(${_source()}, $retention, by ${scope.name})',
  };

  /// Gives the name of the header for a header key, or the source for a body key.
  String _source() => switch (key) {
    HeaderKeySource(:final name) => name.toLowerCase(),
    final source => '$source',
  };
}
