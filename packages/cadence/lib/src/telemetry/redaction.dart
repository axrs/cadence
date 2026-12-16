/// The redaction pass: the one rule for the values that go to a log or a trace.
library;

import 'package:cadence_contract/cadence_contract.dart';

import '../trace/debug_header.dart';
import '../trace/decision_trace.dart';

/// The rule that removes secrets from values, and bounds long values, before a sink gets them.
///
/// The logger applies [apply] to each record before it writes the record. A trace applies the same rule in
/// `DecisionTrace.toData`. Each sink gets the same values.
///
/// The pass does these changes:
///
/// * A received value from a cookie becomes `Redacted`.
/// * A received value from a header in [headers] or [extraHeaders], or a header that a matcher of [headerMatchers]
///   finds, becomes `Redacted`. The name of the header stays.
/// * A received value from a query parameter in [queryParams] or [extraQueryParams], or a parameter that a matcher of
///   [queryParamMatchers] finds, becomes `Redacted`.
/// * A text longer than [maxValueLength] characters is cut. It ends with `…` and the length of the original text.
///
/// A field of a `SensitiveField` does not keep its received value, so its issues are already redacted.
final class Redaction {
  /// Makes the standard rule.
  ///
  /// To add names to the standard names, give them in [extraHeaders] and [extraQueryParams]. Do not give [headers] or
  /// [queryParams] for this: they replace the standard names, so `authorization` and `cookie` are then not redacted.
  ///
  /// To redact a family of names, give a [NameMatcher] in [headerMatchers] or [queryParamMatchers]:
  ///
  /// ```dart
  /// const Redaction.standard(
  ///   headerMatchers: [NameMatcher.prefix('x-secret-')],
  ///   queryParamMatchers: [NameMatcher.suffix('_token'), NameMatcher.exact('access_token')],
  /// )
  /// ```
  const Redaction.standard({
    this.headers = standardHeaders,
    this.queryParams = standardQueryParams,
    this.extraHeaders = const {},
    this.extraQueryParams = const {},
    this.headerMatchers = const [],
    this.queryParamMatchers = const [],
    this.maxValueLength = 256,
    this.namespace = Problem.defaultNamespace,
  });

  /// The headers that the standard rule redacts. The names are in lowercase.
  static const standardHeaders = {
    'authorization',
    'proxy-authorization',
    'cookie',
    'set-cookie',
    'x-api-key',
    'x-hub-signature',
    'x-hub-signature-256',
    'stripe-signature',
    'webhook-signature',
    'cadence-debug',
  };

  /// The query parameters that the standard rule redacts.
  static const standardQueryParams = {'token', 'code', 'signature', 'key'};

  /// The names of the headers whose values the pass redacts. The names are in lowercase.
  ///
  /// The default is [standardHeaders]. A value that you give replaces the standard names.
  final Set<String> headers;

  /// The names of the query parameters whose values the pass redacts.
  ///
  /// The default is [standardQueryParams]. A value that you give replaces the standard names.
  final Set<String> queryParams;

  /// The names of the headers whose values the pass redacts, in addition to [headers]. The names are in lowercase.
  final Set<String> extraHeaders;

  /// The names of the query parameters whose values the pass redacts, in addition to [queryParams].
  final Set<String> extraQueryParams;

  /// Each header name that the pass redacts: [headers] and [extraHeaders].
  Set<String> get allHeaders => {...headers, ...extraHeaders};

  /// Each query parameter name that the pass redacts: [queryParams] and [extraQueryParams].
  Set<String> get allQueryParams => {...queryParams, ...extraQueryParams};

  /// The matchers of the headers whose values the pass redacts, in addition to [headers].
  final List<NameMatcher> headerMatchers;

  /// The matchers of the query parameters whose values the pass redacts, in addition to [queryParams].
  final List<NameMatcher> queryParamMatchers;

  /// Gives `true` if the pass redacts the value of the header [name]. The case of [name] does not matter.
  ///
  /// If [headers] has `cadence-debug`, the debug header of each namespace is also a secret, for example
  /// `shop-debug`.
  bool redactsHeader(String name) {
    final lower = name.toLowerCase();
    return headers.contains(lower) ||
        extraHeaders.contains(lower) ||
        (headers.contains(DebugHeader.name) && lower.endsWith('-debug')) ||
        headerMatchers.any((matcher) => matcher.matches(lower));
  }

  /// Gives `true` if the pass redacts the value of the query parameter [name].
  bool redactsQueryParam(String name) =>
      queryParams.contains(name) ||
      extraQueryParams.contains(name) ||
      queryParamMatchers.any((matcher) => matcher.matches(name));

  /// The maximum number of characters of a text. A longer text is cut.
  final int maxValueLength;

  /// The namespace of the issue codes of the framework. Each issue gets the code that a client sees, for example
  /// `shop.not_found` in place of `cadence.not_found`.
  ///
  /// `App.build` sets the namespace of the app, so you do not give it.
  final String namespace;

  /// Returns a copy of this rule with the [namespace].
  Redaction withNamespace(String namespace) => .standard(
    headers: headers,
    queryParams: queryParams,
    extraHeaders: extraHeaders,
    extraQueryParams: extraQueryParams,
    headerMatchers: headerMatchers,
    queryParamMatchers: queryParamMatchers,
    maxValueLength: maxValueLength,
    namespace: namespace,
  );

  /// Returns the code that a client sees for each issue of [issues], in the [namespace].
  List<String> codes(Iterable<Issue> issues) => [
    for (final issue in issues) Problem.publicCode(issue.code, namespace: namespace),
  ];

  /// Returns [value] without secrets and with each text bounded.
  ///
  /// The result is Data. These values change:
  ///
  /// * An `Issue` or `Issues` becomes the Data of a problem issue, after [issue] applies. The code is in the
  ///   [namespace].
  /// * A `DecisionTrace` or a `TraceStep` becomes its Data, after this rule applies.
  /// * A text longer than [maxValueLength] is cut.
  /// * A value that is not Data becomes its debug form, then the pass bounds it.
  ///
  /// The pass does not change a Data wrapper, a number, a boolean or `null`. This method does not throw.
  Object? apply(Object? value) => switch (value) {
    null || bool() || num() || BigInt() || DataTimestamp() || DataBytes() || DataDecimal() => value,
    String() => text(value),
    Issue() => Problem.issueToData(issue(value), namespace: namespace),
    Issues() => [for (final item in value) Problem.issueToData(issue(item), namespace: namespace)],
    DecisionTrace() => value.toData(redaction: this),
    TraceStep() => value.toData(redaction: this),
    List<Object?>() => [for (final item in value) apply(item)],
    Map<String, Object?>() => {for (final MapEntry(:key, :value) in value.entries) key: apply(value)},
    _ => text(Data.debug(value)),
  };

  /// Returns [value] cut to [maxValueLength] characters.
  ///
  /// If the text is cut, it ends with `…` and the length of the original text, for example `abc… (300 characters)`.
  /// A shorter text does not change.
  String text(String value) {
    final runes = value.runes;
    final length = runes.length;
    if (length <= maxValueLength) return value;
    return '${String.fromCharCodes(runes.take(maxValueLength))}… ($length characters)';
  }

  /// Returns a copy of [issue] without secrets. The causes of the issue get the same rule.
  ///
  /// If the source and the name of the value are secret, a `Recorded` value becomes `Redacted`. Another `Recorded`
  /// value is bounded with [apply].
  Issue issue(Issue issue) {
    final causes = issue.causes;
    return issue.withReceived(
      switch (issue.received) {
        Recorded(value: final String text) when _secret(issue) => Redacted(length: text.length),
        Recorded() when _secret(issue) => const Redacted(),
        Recorded(:final value) => Recorded(apply(value)),
        final other => other,
      },
      causes: causes == null ? null : Issues.of(this.issue(causes.first), rest: causes.skip(1).map(this.issue)),
    );
  }

  /// Whether the received value of [issue] is a secret, because of its source and its name.
  bool _secret(Issue issue) {
    final name = switch (issue.at.segments) {
      [FieldKey(:final name), ...] => name,
      _ => null,
    };
    return switch (issue.source) {
      .cookie => true,
      .header => name == null || redactsHeader(name),
      .query => name != null && redactsQueryParam(name),
      .path || .body || .auth || .resource || .store || .upstream || .internal => false,
    };
  }
}

/// A rule that finds the names of headers or query parameters, for `Redaction`.
///
/// [NameMatcher.exact], [NameMatcher.prefix] and [NameMatcher.suffix] compare the names with no attention to case.
/// [NameMatcher.custom] gets the name as the request has it.
///
/// ```dart
/// bool _isSecret(String name) => name.startsWith('internal.');
///
/// const matchers = [
///   NameMatcher.exact('access_token'),
///   NameMatcher.prefix('x-internal-'),
///   NameMatcher.suffix('_key'),
///   NameMatcher.custom(_isSecret),
/// ];
/// ```
final class NameMatcher {
  /// Finds the name [text] only.
  const NameMatcher.exact(this.text) : kind = 'exact', _onName = null;

  /// Finds each name that starts with [text].
  const NameMatcher.prefix(this.text) : kind = 'prefix', _onName = null;

  /// Finds each name that ends with [text].
  const NameMatcher.suffix(this.text) : kind = 'suffix', _onName = null;

  /// Finds each name for which [test] gives `true`.
  ///
  /// Give a top-level function or a static method, so that the matcher can be `const`. Make sure that [test] does
  /// not throw. If [test] throws, the pass redacts the value.
  const NameMatcher.custom(bool Function(String name) test) : kind = 'custom', text = '', _onName = test;

  /// The form of the matcher: `exact`, `prefix`, `suffix` or `custom`.
  final String kind;

  /// The text that the matcher compares, or an empty text for a custom matcher.
  final String text;

  final bool Function(String name)? _onName;

  /// Gives `true` if the matcher finds [name]. This method does not throw.
  bool matches(String name) {
    if (_onName case final custom?) {
      try {
        return custom(name);
      } on Object {
        return true;
      }
    }
    final lower = name.toLowerCase();
    final pattern = text.toLowerCase();
    return switch (kind) {
      'prefix' => lower.startsWith(pattern),
      'suffix' => lower.endsWith(pattern),
      _ => lower == pattern,
    };
  }

  @override
  String toString() => kind == 'custom' ? 'NameMatcher.custom' : 'NameMatcher.$kind($text)';
}
