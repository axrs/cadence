/// The matchers for issues, for problem responses and for `Checked` results.
library;

import 'package:cadence_contract/cadence_contract.dart';
import 'package:matcher/matcher.dart';

import 'mk_response.dart';

/// Matches an issue whose fields match each field that you give. A field that you do not give matches all values.
///
/// The matcher accepts these values:
///
/// - An `Issue`.
/// - The Data of an issue in a problem body, for example an item of `hasProblem(issues: …)`. This Data has no
///   `kind`.
/// - `Issues`, or a list of issues: one issue must match.
/// - An `MkResponse`: one of its issues must match.
///
/// The [source] can be an `IssueSource` or its name. The [hint] is a `Hint` for an `Issue`, and the Data of the hint
/// for a problem body. A value that is not a matcher must be equal.
///
/// ```dart
/// expect(res, hasIssue(code: 'cadence.not_found'));
/// expect(res.issues, hasIssue(kind: isA<NotFound>(), pointer: '/path/id'));
/// ```
Matcher hasIssue({Object? code, Object? kind, Object? source, Object? pointer, Object? hint, Object? params}) =>
    _HasIssue({
      'code': ?_wrap(code),
      'kind': ?_wrap(kind),
      'source': ?_wrap(source),
      'pointer': ?_wrap(pointer),
      'hint': ?_wrap(hint),
      'params': ?_wrap(params),
    }, source);

/// Matches issues that have exactly one issue for each matcher in [issueMatchers], in any order.
///
/// The matcher accepts `Issues`, a list of issues, or an `MkResponse`. Use [hasIssue] for each item.
Matcher hasOnlyIssues(List<Matcher> issueMatchers) => _OnIssues(unorderedMatches(issueMatchers));

/// Matches an `MkResponse` whose body is an RFC 9457 problem.
///
/// The `Content-Type` must be a problem type, for example `application/problem+json`. The [status] matches the
/// status in the body. The [issues] matcher gets the list of the issues in the body, as Data.
///
/// ```dart
/// expect(res, hasProblem(status: 409, issues: contains(hasIssue(code: 'shop.sku_taken'))));
/// ```
Matcher hasProblem({Object? status, Object? issues}) => _HasProblem(_wrap(status), _wrap(issues));

/// Matches a `Pass`. If you give a [valueMatcher], the value must also match it.
Matcher isPass([Object? valueMatcher]) =>
    _OnChecked(pass: true, valueMatcher == null ? null : wrapMatcher(valueMatcher));

/// Matches a `Fail`. If you give an [issuesMatcher], the `Issues` must also match it.
///
/// ```dart
/// expect(schema.parse(data), isFail(hasIssue(pointer: '/postcode')));
/// ```
Matcher isFail([Object? issuesMatcher]) =>
    _OnChecked(pass: false, issuesMatcher == null ? null : wrapMatcher(issuesMatcher));

Matcher? _wrap(Object? value) => value == null ? null : wrapMatcher(value);

/// Shows issues as a short list of codes and pointers.
String _show(Iterable<Object?> issues) => [
  for (final issue in issues)
    switch (issue) {
      _Seen(:final code, issue: Issue(:final pointer?)) || Issue(:final code, :final pointer?) => '$code at $pointer',
      _Seen(:final code) || Issue(:final code) => code,
      {'code': final code, 'pointer': final pointer?} => '${code ?? 'null'} at $pointer',
      {'code': final code} => '${code ?? 'null'}',
      _ => '${issue ?? 'null'}',
    },
].toString();

/// An issue of an `MkResponse` of an app with a namespace that is not `cadence`.
///
/// The [code] is the code that the client sees. The other fields come from the [issue].
final class _Seen {
  _Seen(this.issue, String namespace) : code = Problem.publicCode(issue.code, namespace: namespace);

  /// The issue of the trace.
  final Issue issue;

  /// The code of [issue] in the namespace of the app.
  final String code;
}

/// Gives the issues of [item], or `null` if [item] has no issues.
///
/// If the app of an `MkResponse` has a namespace, each issue is a [_Seen], with the code that the client sees.
List<Object?>? _issuesOf(Object? item) => switch (item) {
  MkResponse(:final issues, namespace: Problem.defaultNamespace) => issues?.toList(),
  MkResponse(:final issues, :final namespace) => issues?.map((issue) => _Seen(issue, namespace)).toList(),
  Iterable<Object?>() => item.toList(),
  _ => null,
};

final class _HasIssue extends Matcher {
  const _HasIssue(this._fields, this._source);

  final Map<String, Matcher> _fields;
  final Object? _source;

  /// Gives the value of the field [name] of one [issue], or [_none] if the issue does not have the field.
  Object? _field(Object? issue, String name) => switch ((issue, name)) {
    (final _Seen seen, 'code') => seen.code,
    (final _Seen seen, _) => _field(seen.issue, name),
    (final Issue issue, 'code') => issue.code,
    (final Issue issue, 'kind') => issue.kind,
    (final Issue issue, 'source') => _source is String ? issue.source.name : issue.source,
    (final Issue issue, 'pointer') => issue.pointer,
    (final Issue issue, 'hint') => issue.hint,
    (final Issue issue, 'params') => issue.params,
    (Map<Object?, Object?> _, 'kind') => _none,
    (final Map<Object?, Object?> data, 'source') => _source is IssueSource ? _byName(data['source']) : data['source'],
    (final Map<Object?, Object?> data, 'params') => data['params'] ?? const <String, Object?>{},
    (final Map<Object?, Object?> data, _) => data[name],
    // The case above stops the case of the map for `kind`, so the cases stay apart.
    // ignore: no-equal-switch-expression-cases
    _ => _none,
  };

  static Object? _byName(Object? name) => IssueSource.values.where((source) => source.name == name).firstOrNull;

  /// The name of the first field of [issue] that does not match, or `null` if all fields match.
  String? _firstMismatch(Object? issue) {
    for (final MapEntry(key: name, value: matcher) in _fields.entries) {
      final value = _field(issue, name);
      if (identical(value, _none) || !matcher.matches(value, {})) return name;
    }
    return null;
  }

  bool _isIssue(Object? item) => item is Issue || item is _Seen || item is Map<Object?, Object?>;

  @override
  bool matches(Object? item, Map<Object?, Object?> matchState) {
    if (_isIssue(item)) return _firstMismatch(item) == null;
    return _issuesOf(item)?.any((issue) => _isIssue(issue) && _firstMismatch(issue) == null) ?? false;
  }

  @override
  Description describe(Description description) {
    if (_fields.isEmpty) return description.add('an issue');
    description.add('an issue with ');
    var first = true;
    for (final MapEntry(key: name, value: matcher) in _fields.entries) {
      if (!first) description.add(', ');
      first = false;
      description.add('$name ').addDescriptionOf(matcher);
    }
    return description;
  }

  @override
  Description describeMismatch(
    Object? item,
    Description mismatchDescription,
    Map<Object?, Object?> matchState,
    bool verbose,
  ) {
    if (_isIssue(item)) {
      final name = _firstMismatch(item)!;
      final value = _field(item, name);
      if (identical(value, _none)) return mismatchDescription.add('has no $name, because it is the Data of an issue');
      return mismatchDescription.add('has $name ').addDescriptionOf(value);
    }
    return switch (_issuesOf(item)) {
      null when item is MkResponse => mismatchDescription.add('has no issues, because its status is ${item.status}'),
      null => mismatchDescription.add('is not an issue, issues or an MkResponse'),
      final issues => mismatchDescription.add('has no issue that matches, in ${_show(issues)}'),
    };
  }
}

/// A value that shows that an issue does not have a field.
const _none = Object();

final class _OnIssues extends Matcher {
  const _OnIssues(this._inner);

  final Matcher _inner;

  @override
  bool matches(Object? item, Map<Object?, Object?> matchState) {
    final issues = _issuesOf(item);
    return issues != null && _inner.matches(issues, matchState);
  }

  @override
  Description describe(Description description) => description.add('only the issues ').addDescriptionOf(_inner);

  @override
  Description describeMismatch(
    Object? item,
    Description mismatchDescription,
    Map<Object?, Object?> matchState,
    bool verbose,
  ) {
    final issues = _issuesOf(item);
    if (issues == null) {
      return item is MkResponse
          ? mismatchDescription.add('has no issues, because its status is ${item.status}')
          : mismatchDescription.add('is not issues or an MkResponse');
    }
    mismatchDescription.add('has the issues ${_show(issues)}, ');
    return _inner.describeMismatch(issues, mismatchDescription, matchState, verbose);
  }
}

final class _HasProblem extends Matcher {
  const _HasProblem(this._status, this._issues);

  final Matcher? _status;
  final Matcher? _issues;

  /// The problem body of [item], or the reason why it has no problem body.
  static (Map<Object?, Object?>?, String) _problem(Object? item) {
    if (item is! MkResponse) return (null, 'is not an MkResponse');
    final type = item.contentType?.essence;
    if (type == null || !type.startsWith('application/problem+')) {
      return (null, 'has the content type ${type ?? 'none'}, not a problem type');
    }
    return switch (item.data) {
      final Map<Object?, Object?> body when body['issues'] is List<Object?> => (body, ''),
      // The body is decoded JSON, and each JSON value gives a text.
      // ignore: avoid-default-tostring
      _ => (null, 'has a body that is not a problem: ${item.decoded}'),
    };
  }

  @override
  bool matches(Object? item, Map<Object?, Object?> matchState) {
    final (body, _) = _problem(item);
    if (body == null) return false;
    return (_status?.matches(body['status'], matchState) ?? true) && (_issues?.matches(body['issues'], {}) ?? true);
  }

  @override
  Description describe(Description description) {
    description.add('an MkResponse with a problem');
    if (_status case final status?) description.add(', status ').addDescriptionOf(status);
    if (_issues case final issues?) description.add(', issues ').addDescriptionOf(issues);
    return description;
  }

  @override
  Description describeMismatch(
    Object? item,
    Description mismatchDescription,
    Map<Object?, Object?> matchState,
    bool verbose,
  ) {
    final (body, reason) = _problem(item);
    if (body == null) return mismatchDescription.add(reason);
    return mismatchDescription.add(
      'has a problem with status ${body['status'] ?? 'none'} and the issues ${_show(body['issues']! as List<Object?>)}',
    );
  }
}

final class _OnChecked extends Matcher {
  const _OnChecked(this._inner, {required this.pass});

  final bool pass;
  final Matcher? _inner;

  Object? _content(Checked<Object?> checked) => switch (checked) {
    Pass(:final value) => value,
    Fail(:final issues) => issues,
  };

  @override
  bool matches(Object? item, Map<Object?, Object?> matchState) {
    if (item is! Checked<Object?> || item.isPass != pass) return false;
    final content = _content(item);
    return _inner?.matches(content, matchState) ?? true;
  }

  @override
  Description describe(Description description) {
    description.add(pass ? 'a Pass' : 'a Fail');
    if (_inner case final inner?) {
      description.add(pass ? ' with a value that is ' : ' with issues that are ').addDescriptionOf(inner);
    }
    return description;
  }

  @override
  Description describeMismatch(
    Object? item,
    Description mismatchDescription,
    Map<Object?, Object?> matchState,
    bool verbose,
  ) {
    if (item is! Checked<Object?>) return mismatchDescription.add('is not a Checked');
    switch (item) {
      case Fail(:final issues) when pass:
        return mismatchDescription.add('is a Fail with the issues ${_show(issues)}');
      case Pass(:final value) when !pass:
        return mismatchDescription.add('is a Pass with the value ').addDescriptionOf(value);
      case Pass() || Fail():
        final content = _content(item);
        if (content is Issues) mismatchDescription.add('has the issues ${_show(content)}, ');
        return _inner!.describeMismatch(content, mismatchDescription, matchState, verbose);
    }
  }
}
