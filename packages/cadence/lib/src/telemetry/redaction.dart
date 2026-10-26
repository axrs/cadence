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
/// * A received value from a header in [headers] becomes `Redacted`. The name of the header stays.
/// * A received value from a query parameter in [queryParams] becomes `Redacted`.
/// * A text longer than [maxValueLength] characters is cut. It ends with `…` and the length of the original text.
///
/// A field of a `SensitiveField` does not keep its received value, so its issues are already redacted.
final class Redaction {
  /// Makes the standard rule. You can add names to [headers] and [queryParams], or change [maxValueLength].
  const Redaction.standard({
    this.headers = standardHeaders,
    this.queryParams = standardQueryParams,
    this.maxValueLength = 256,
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
  final Set<String> headers;

  /// The names of the query parameters whose values the pass redacts.
  final Set<String> queryParams;

  /// The maximum number of characters of a text. A longer text is cut.
  final int maxValueLength;

  /// Returns [value] without secrets and with each text bounded.
  ///
  /// The result is Data. These values change:
  ///
  /// * An `Issue` or `Issues` becomes the Data of a problem issue, after [issue] applies.
  /// * A `DecisionTrace` or a `TraceStep` becomes its Data, after this rule applies.
  /// * A text longer than [maxValueLength] is cut.
  /// * A value that is not Data becomes its debug form, then the pass bounds it.
  ///
  /// The pass does not change a Data wrapper, a number, a boolean or `null`. This method does not throw.
  Object? apply(Object? value) => switch (value) {
    null || bool() || num() || BigInt() || DataTimestamp() || DataBytes() || DataDecimal() => value,
    String() => text(value),
    Issue() => Problem.issueToData(issue(value)),
    Issues() => [for (final item in value) Problem.issueToData(issue(item))],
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
        Recorded(value: final String text) when _secret(issue) => Redacted(text.length),
        Recorded() when _secret(issue) => const Redacted(),
        Recorded(:final value) => Recorded(apply(value)),
        final other => other,
      },
      causes: causes == null ? null : Issues.of(this.issue(causes.first), causes.skip(1).map(this.issue)),
    );
  }

  /// Whether the header [name] is a secret.
  ///
  /// If [headers] has `cadence-debug`, the debug header of each namespace is also a secret, for example
  /// `shop-debug`.
  bool _secretHeader(String name) =>
      headers.contains(name) || (headers.contains(DebugHeader.name) && name.endsWith('-debug'));

  /// Whether the received value of [issue] is a secret, because of its source and its name.
  bool _secret(Issue issue) {
    final name = switch (issue.at.segments) {
      [FieldKey(:final name), ...] => name,
      _ => null,
    };
    return switch (issue.source) {
      IssueSource.cookie => true,
      IssueSource.header => name == null || _secretHeader(name.toLowerCase()),
      IssueSource.query => name != null && queryParams.contains(name),
      _ => false,
    };
  }
}
