/// An issue: one problem, with its kind, its source, its path and the help for the caller.
library;

import 'api_version.dart';
import 'issue_kind.dart';
import 'issue_path.dart';
import 'issues.dart';
import 'problem.dart';

/// How serious an issue is.
enum Severity {
  /// The operation cannot continue.
  error,

  /// The operation can continue, but the caller must know about the issue.
  warning,

  /// The caller uses a feature that a later version removes. The response tells the caller in its headers.
  deprecation,
}

/// What an issue keeps of the value that the caller sent.
sealed class Received {
  /// Makes a record of the received value.
  const Received();
}

/// The issue keeps the received value, and the problem details can show it.
final class Recorded extends Received {
  /// Keeps [value].
  const Recorded(this.value);

  /// The value that the caller sent.
  final Object? value;

  @override
  String toString() => 'Recorded(${value ?? 'null'})';
}

/// The issue does not keep the received value, because the value is sensitive.
final class Redacted extends Received {
  /// Records that a sensitive value was received. [length] is the length of the original value, if it is known.
  const Redacted([this.length]);

  /// The length of the original value, or `null` if it is not known.
  final int? length;

  @override
  String toString() => length == null ? 'Redacted()' : 'Redacted($length)';
}

/// The issue has no record of a received value.
final class Unrecorded extends Received {
  /// Makes the empty record.
  const Unrecorded();

  @override
  String toString() => 'Unrecorded()';
}

/// Help that tells the caller how to correct an issue.
sealed class Hint {
  /// Makes a hint.
  const Hint();

  /// The text of the hint. Each subclass gives it.
  @override
  // The declaration tells DCM that each subclass gives a text. It is not a new implementation.
  // ignore: avoid-unnecessary-overrides
  String toString();
}

/// The caller possibly meant [candidate], for example a field name with a typing error.
final class DidYouMean extends Hint {
  /// Makes a hint with [candidate].
  const DidYouMean(this.candidate);

  /// The value that the caller possibly meant.
  final String candidate;

  @override
  String toString() => 'DidYouMean($candidate)';
}

/// An example of a correct value.
final class Expected extends Hint {
  /// Makes a hint with [example].
  const Expected(this.example);

  /// A correct value.
  final Object? example;

  @override
  String toString() => 'Expected(${example ?? 'null'})';
}

/// The values that are correct.
final class AllowedValues extends Hint {
  /// Makes a hint with [values].
  const AllowedValues(this.values);

  /// All correct values.
  final List<Object?> values;

  @override
  String toString() => 'AllowedValues($values)';
}

/// The reason why a rule applies, for example for a rule between two fields.
final class Because extends Hint {
  /// Makes a hint with [reason].
  const Because(this.reason);

  /// The reason, in words for the caller.
  final String reason;

  @override
  String toString() => 'Because($reason)';
}

/// The resource is not in the requested API version, but it is in the [versions].
final class AvailableIn extends Hint {
  /// Makes a hint with [versions].
  const AvailableIn(this.versions);

  /// The API versions that have the resource.
  final List<ApiVersion> versions;

  @override
  String toString() => 'AvailableIn(${versions.join(', ')})';
}

/// The time to wait before the caller tries again.
final class RetryAfter extends Hint {
  /// Makes a hint with [after].
  const RetryAfter(this.after);

  /// The time to wait.
  final Duration after;

  @override
  String toString() => 'RetryAfter($after)';
}

/// One problem that an operation found.
///
/// The [kind] tells what is wrong. The [source] and the path [at] tell where the problem is. The other fields help
/// the caller to correct the problem.
///
/// ```dart
/// Issue(const SkuTaken('A-1'), at: IssuePath.body / 'sku')   // source body, pointer /body/sku
/// ```
final class Issue {
  /// Makes an issue of the kind [kind].
  ///
  /// If you do not give [source], the source of [at] applies. If [at] is relative, `kind.defaultSource` applies.
  Issue(
    this.kind, {
    IssueSource? source,
    this.at = IssuePath.root,
    this.severity = Severity.error,
    this.received = const Unrecorded(),
    this.hint,
    this.causes,
    this.atKey = false,
  }) : source = source ?? at.source ?? kind.defaultSource;

  /// What is wrong.
  final IssueKind kind;

  /// The part of the exchange where the problem is.
  final IssueSource source;

  /// The path to the value that has the problem.
  final IssuePath at;

  /// How serious the problem is.
  final Severity severity;

  /// What the issue keeps of the value that the caller sent.
  final Received received;

  /// Help for the caller, or `null` if there is no help.
  final Hint? hint;

  /// The issues that caused this issue, or `null`. For example, a union has the issues of each variant that it tried.
  final Issues? causes;

  /// Whether the problem is in the key of a map, and not in its value. The [at] path then ends with the key.
  ///
  /// If `true`, the [params] contain `key: true`, so that a client can show the key.
  final bool atKey;

  /// The code of the [kind], for example `cadence.too_small`.
  String get code => kind.code;

  /// The status of the [kind].
  int get status => kind.status;

  /// Whether the client can see this issue. It comes from the [kind].
  Visibility get visibility => kind.visibility;

  /// The params of the [kind]. If [atKey] is `true`, the params also contain `key: true`.
  Map<String, Object?> get params => atKey ? {...kind.params, 'key': true} : kind.params;

  /// The RFC 6901 JSON Pointer to the value, for example `/body/items/0/sku`.
  ///
  /// If [at] is relative and the [source] is a part of the request, the pointer starts with the name of the source.
  /// The pointer is `null` if the source is not a part of the request and [at] has no segments.
  String? get pointer {
    final full = at.source == null && source.inRequest ? _join(source, at.segments) : at;
    final pointer = full.pointer;
    return pointer.isEmpty ? null : pointer;
  }

  /// Returns a copy of this issue that has the source [source].
  ///
  /// The path keeps its segments and starts from [source]. Use it to put the issues of a nested parse under the
  /// source that the reader parsed.
  Issue under(IssueSource source) => _copy(source, _join(source, at.segments));

  /// Returns a copy of this issue with [segment] added at the start of the path.
  ///
  /// Use it to add the key or the index of a parent value.
  Issue prefixed(PathSegment segment) => _copy(source, _join(at.source, [segment, ...at.segments]));

  /// Returns a copy of this issue at the path [at]. The old path is not kept.
  ///
  /// If [at] has a source root, the copy has that source. Otherwise the copy keeps the source of this issue. Use it
  /// to put an issue without a pointer at a field. An example is a `SkuTaken` from a store at
  /// `IssuePath.body / 'sku'`.
  Issue rehome(IssuePath at) => _copy(at.source ?? source, at);

  /// Returns a copy of this issue that does not keep the received value. The causes do not keep it too.
  ///
  /// A `Recorded` value becomes `Redacted`. If the value is a `String`, the `Redacted` keeps its length.
  Issue redacted() => withReceived(switch (received) {
    Recorded(value: final String text) => Redacted(text.length),
    Recorded() => const Redacted(),
    final other => other,
  }, causes: causes?.redacted());

  /// Returns a copy of this issue that keeps [received]. If you give [causes], the copy has them in place of
  /// the causes of this issue.
  Issue withReceived(Received received, {Issues? causes}) => .new(
    kind,
    source: source,
    at: at,
    severity: severity,
    received: received,
    hint: hint,
    causes: causes ?? this.causes,
    atKey: atKey,
  );

  /// Returns a copy of this issue with no causes.
  Issue withoutCauses() => .new(
    kind,
    source: source,
    at: at,
    severity: severity,
    received: received,
    hint: hint,
    atKey: atKey,
  );

  /// Returns a copy of this issue that is about the key of a map. See [atKey].
  Issue keyed() => .new(
    kind,
    source: source,
    at: at,
    severity: severity,
    received: received,
    hint: hint,
    causes: causes,
    atKey: true,
  );

  Issue _copy(IssueSource source, IssuePath at) => .new(
    kind,
    source: source,
    at: at,
    severity: severity,
    received: received,
    hint: hint,
    causes: causes,
    atKey: atKey,
  );

  static IssuePath _join(IssueSource? source, List<PathSegment> segments) =>
      segments.fold(source == null ? IssuePath.root : IssuePath.from(source), (path, s) => path.append(s));

  /// Gives one line that describes the issue for a person: the code, the pointer, and the hint.
  ///
  /// The pointer is the path of [at], as the check gave it, for example `/settings/namespace` of a startup issue.
  /// The line has no pointer if the path is empty. A warning starts with `warning: `. The code is in the
  /// [namespace], as a client sees it. For example:
  ///
  /// ```text
  /// cadence.duplicate_item at /routes/GetNote: the route GET /notes/{noteId} has the same name
  /// warning: cadence.inconsistent at /settings/work: give a work, or UnitOfWork.none
  /// ```
  ///
  /// Use this line in each output of a startup issue. Examples are a log, a test failure and the output of a
  /// command.
  String describe({String namespace = Problem.defaultNamespace}) => [
    if (severity == .warning) 'warning: ',
    Problem.publicCode(code, namespace: namespace),
    if (at.pointer.isNotEmpty) ' at ${at.pointer}',
    if (hint case final hint?) ': ${describeHint(hint)}',
  ].join();

  /// Gives the text of the [hint] for a person, for example `did you mean title?`.
  static String describeHint(Hint hint) => switch (hint) {
    Because(:final reason) => reason,
    DidYouMean(:final candidate) => 'did you mean $candidate?',
    Expected(:final example?) => 'expected $example',
    Expected() => 'expected no value',
    AllowedValues(:final values) => 'the allowed values are ${values.join(', ')}',
    AvailableIn(:final versions) => 'available in ${versions.join(', ')}',
    RetryAfter(:final after) => 'retry after ${after.inSeconds} s',
  };

  @override
  String toString() => [
    'Issue(',
    code,
    if (pointer case final pointer?) ' at $pointer',
    if (hint case final hint?) ': ${describeHint(hint)}',
    ')',
  ].join();
}
