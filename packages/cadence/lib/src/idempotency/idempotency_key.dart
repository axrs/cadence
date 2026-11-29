/// The `Idempotency-Key` header: its settings and its parser.
library;

import 'package:cadence_contract/cadence_contract.dart';

/// The settings of the idempotency keys of an app.
final class IdempotencyPolicy {
  /// Makes the settings.
  const IdempotencyPolicy({
    this.acceptBareToken = true,
    this.lease = const Duration(minutes: 1),
    this.requireDeclaration = true,
  });

  /// Whether the engine accepts a key with no quotes, for example `Idempotency-Key: 8e03978e-…`.
  ///
  /// The header is a Structured Field string, so the correct form has quotes. Many clients send the key with no
  /// quotes. Thus the default is `true`.
  final bool acceptBareToken;

  /// The maximum time of a claim on a key. The default is 1 minute.
  ///
  /// A store with a leased claim keeps the claim for this time. If the process stops, another request can claim
  /// the key after this time. `App.build` fails if the lease is not longer than the timeout of an endpoint that
  /// uses keys.
  final Duration lease;

  /// Whether each `POST` and each `PATCH` endpoint must declare its idempotency. The default is `true`.
  ///
  /// If it is `true`, `App.build` fails for a `POST` or a `PATCH` endpoint with `Idempotency.none`. Declare
  /// `Idempotency.required`, `Idempotency.optional` or `Idempotency.notApplicable` with a reason.
  final bool requireDeclaration;
}

/// Reads the idempotency key of a request from its [parts], at the source of `declaration.key`.
///
/// For a header source, the result is as [idempotencyKeyOf] gives it. For a body source, the key is the text of
/// the top-level field of the decoded body:
///
/// - `Pass(null)` if the endpoint does not use keys, or if the key is optional and the body has no such field.
/// - `Fail` with `Required` at `/body/<field>` if the key is required and the body has no such field.
/// - `Fail` with the issues of `IdempotencyRules.providerKey` if the value is not a correct key.
///
/// This function does not throw.
Checked<String?> idempotencyKeyFrom(Idempotency declaration, RequestParts parts, {required bool acceptBareToken}) {
  if (!declaration.usesKeys) return const Pass(null);
  switch (declaration.key) {
    case HeaderKeySource(:final name):
      return idempotencyKeyOf(
        declaration,
        parts.headers[name.toLowerCase()] ?? const [],
        acceptBareToken: acceptBareToken,
      );
    case final BodyKeySource source:
      return _bodyKeyOf(declaration, source, parts.body?.data);
  }
}

/// Reads the idempotency key from the field of [source] in the Data of the [body].
///
/// A missing key is a `Required` issue only if the key is required.
Checked<String?> _bodyKeyOf(Idempotency declaration, BodyKeySource source, Object? body) {
  final at = source.at;
  final value = switch (body) {
    final Map<String, Object?> map => map[source.field],
    _ => null,
  };
  if (value == null) {
    return declaration.mode == .required ? Fail(Issues.single(const Required(), at: at)) : const Pass(null);
  }
  return switch (IdempotencyRules.providerKey.parse(value)) {
    Pass(:final value) => Pass(value),
    Fail(:final issues) => Fail(issues.rehome(at)),
  };
}

/// Reads the idempotency key of a request from the [values] of the header of [declaration].
///
/// The result is:
///
/// - `Pass(null)` if the endpoint does not use keys, or if the key is optional and the request has none.
/// - `Pass(key)` with the text of the key, with no quotes.
/// - `Fail` with `Required` if the key is required and the request has none.
/// - `Fail` with `InvalidFormat` if the value is not a Structured Field string. If [acceptBareToken] is `true`, a
///   value with no quotes is also correct.
/// - `Fail` with the issues of `IdempotencyRules.key` if the text is not a correct key.
///
/// Each issue is at `/header/<name>`. This function does not throw.
Checked<String?> idempotencyKeyOf(Idempotency declaration, List<String> values, {required bool acceptBareToken}) {
  if (!declaration.usesKeys) return const Pass(null);
  final at = switch (declaration.key) {
    final HeaderKeySource source => source.at,
    BodyKeySource() => IssuePath.header / declaration.header,
  };
  final present = [
    for (final value in values)
      if (value.trim().isNotEmpty) value.trim(),
  ];
  if (present.isEmpty) {
    return declaration.mode == .required ? Fail(Issues.single(const Required(), at: at)) : const Pass(null);
  }
  // More than one value is a list, not one string.
  final text = present.length == 1 ? _unquote(present.single, acceptBareToken: acceptBareToken) : null;
  if (text == null) return Fail(Issues.single(const InvalidFormat(Format.pattern('quoted_string')), at: at));
  return switch (IdempotencyRules.key.parse(text)) {
    Pass(:final value) => Pass(value),
    Fail(:final issues) => Fail(issues.rehome(at)),
  };
}

/// Gives the text of the Structured Field string [value], or `null` if [value] is not one (RFC 9651, section 3.3.3).
///
/// If [acceptBareToken] is `true`, a value with no quotes at the start is the text itself.
String? _unquote(String value, {required bool acceptBareToken}) {
  if (!value.startsWith('"')) return acceptBareToken ? value : null;
  final text = StringBuffer();
  for (var i = 1; i < value.length; i++) {
    final char = value[i];
    if (char == '"') return i == value.length - 1 ? text.toString() : null;
    if (char == r'\') {
      // Only `\"` and `\\` are escapes.
      if (i + 1 >= value.length || (value[i + 1] != '"' && value[i + 1] != r'\')) return null;
      text.write(value[++i]);
      continue;
    }
    final code = char.codeUnitAt(0);
    if (code < 0x20 || code > 0x7E) return null;
    text.write(char);
  }
  // There is no closing quote.
  return null;
}
