/// The matchers for an `MkResponse`: the status, the Data, the contract and the headers.
library;

import 'package:cadence_contract/cadence_contract.dart';
import 'package:matcher/matcher.dart';

import 'mk_response.dart';

/// Matches an [MkResponse] whose status matches [statusOrMatcher].
///
/// ```dart
/// expect(res, hasStatus(200));
/// expect(res, hasStatus(greaterThanOrEqualTo(400)));
/// ```
///
/// If the status does not match, the message also shows the issues of a problem response.
Matcher hasStatus(Object statusOrMatcher) =>
    _Feature('status', wrapMatcher(statusOrMatcher), (res) => Pass(res.status));

/// Matches an [MkResponse] whose decoded Data matches [expected].
///
/// The matcher compares Data, not bytes, so a JSON body and a CBOR body with the same Data both match. If [expected]
/// is not a matcher, the matcher uses `equals`. If the body does not decode, the response does not match.
Matcher hasData(Object? expected) => _Feature('Data', wrapMatcher(expected), (res) => res.decoded);

/// Matches an [MkResponse] whose Data parses with the public [contract].
///
/// If you give a [valueMatcher], the parsed value must also match it. If the Data does not parse, the message shows
/// the issues.
Matcher hasContract<T>(Contract<T> contract, [Object? valueMatcher]) => _Feature(
  'a value of ${contract.name}',
  valueMatcher == null ? anything : wrapMatcher(valueMatcher),
  (res) => res.as(contract),
);

/// Matches an [MkResponse] whose stream ended with a problem item, with the issue [code] and the [status].
///
/// The stream is NDJSON, Server-Sent Events or CSV. A CSV problem row has no status. Give only the [code] for CSV.
///
/// ```dart
/// expect(res, hasStreamProblem(code: 'cadence.not_found', status: 404));
/// ```
Matcher hasStreamProblem({Object? code, Object? status}) => _Feature(
  'a stream that ends with a problem item',
  allOf([
    isA<Map<String, Object?>>(),
    if (status != null) containsPair('status', wrapMatcher(status)),
    if (code != null) containsPair('issues', contains(containsPair('code', wrapMatcher(code)))),
  ]),
  (res) => res.streamProblem,
);

/// Matches an [MkResponse] whose values of the header [name] match [valuesMatcher].
///
/// The values are a `List<String>`, in the order of the response. A header that is not there gives an empty list.
/// The name is not case-sensitive. The matcher reads `MkResponse.allHeaders`, so it also sees the headers of the body:
/// `Content-Type`, `Content-Encoding` and `Content-Length`.
///
/// ```dart
/// expect(res, hasHeader('etag', ['"prd_1.1"']));
/// expect(res, hasHeader('location', [startsWith('/products/')]));
/// ```
Matcher hasHeader(String name, Object valuesMatcher) => _Feature(
  'header $name',
  wrapMatcher(valuesMatcher),
  (res) => Pass(res.allHeaders.values(name)),
);

/// A matcher that reads one feature of an [MkResponse], and gives it to an inner matcher.
///
/// The function [_read] returns a `Checked`. If the result is a `Fail`, the response does not match, and the message
/// shows the issues.
final class _Feature extends Matcher {
  const _Feature(this._name, this._inner, this._read);

  final String _name;
  final Matcher _inner;
  final Checked<Object?> Function(MkResponse res) _read;

  @override
  bool matches(Object? item, Map<Object?, Object?> matchState) {
    if (item is! MkResponse) return false;
    switch (_read(item)) {
      case Fail(:final issues):
        matchState['issues'] = issues;
        return false;
      case Pass(:final value):
        final innerState = <Object?, Object?>{};
        if (_inner.matches(value, innerState)) return true;
        addStateInfo(matchState, {'value': value, 'state': innerState});
        return false;
    }
  }

  @override
  Description describe(Description description) =>
      description.add('an MkResponse with $_name ').addDescriptionOf(_inner);

  @override
  Description describeMismatch(
    Object? item,
    Description mismatchDescription,
    Map<Object?, Object?> matchState,
    bool verbose,
  ) {
    if (item is! MkResponse) return mismatchDescription.add('is not an MkResponse');
    if (matchState['issues'] case final Issues issues) {
      return mismatchDescription.add('does not give $_name, because of the issues ${_codes(issues, item.namespace)}');
    }
    final value = matchState['value'];
    mismatchDescription.add('has $_name ').addDescriptionOf(value);
    final inner = StringDescription();
    _inner.describeMismatch(value, inner, matchState['state']! as Map<Object?, Object?>, verbose);
    if (inner.length > 0) mismatchDescription.add(', which ').add(inner.toString());
    if (item.issues case final issues? when _name == 'status') {
      mismatchDescription.add(', with the issues ${_codes(issues, item.namespace)}');
    }
    return mismatchDescription;
  }

  /// The codes of the [issues] in the [namespace] of the app, as the client sees them, each with its pointer.
  static String _codes(Issues issues, String namespace) => [
    for (final issue in issues)
      switch ((Problem.publicCode(issue.code, namespace: namespace), issue.pointer)) {
        (final code, final pointer?) when pointer.isNotEmpty => '$code at $pointer',
        (final code, _) => code,
      },
  ].toString();
}
