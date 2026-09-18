/// Helpers that the rule descriptors share. The package does not export this library.
library;

import '../checked.dart';
import '../data_values.dart';
import '../issue.dart';
import '../issue_kind.dart';
import '../issues.dart';
import '../schema.dart';

/// The type of [data], as the params of a `TypeMismatch` show it.
DataType dataTypeOf(Object? data) => switch (data) {
  null => DataType.nullValue,
  bool() => DataType.boolean,
  int() || BigInt() => DataType.integer,
  double() => DataType.number,
  String() || DataTimestamp() || DataDecimal() => DataType.string,
  DataBytes() || DataFile() => DataType.bytes,
  List<Object?>() => DataType.array,
  _ => DataType.object,
};

/// Returns a `Fail` with a `TypeMismatch` for [data]. The issue records [data] as the received value.
Fail<T> mismatch<T>(DataType expected, Object? data) => Fail(
  Issues.of(
    Issue(
      TypeMismatch(expected: expected, received: dataTypeOf(data)),
      received: Recorded(data),
    ),
  ),
);

/// Adds an issue to [issues] if [value] is out of the range from [min] to [max].
///
/// The issue records [received] as the received value.
void checkRange(List<Issue> issues, num value, {num? min, num? max, Object? received}) {
  if (min != null && value < min) {
    issues.add(
      Issue(
        TooSmall(Bound(measure: Measure.value, limit: min)),
        received: Recorded(received),
      ),
    );
  }
  if (max != null && value > max) {
    issues.add(
      Issue(
        TooLarge(Bound(measure: Measure.value, limit: max)),
        received: Recorded(received),
      ),
    );
  }
}

/// Returns a `Fail` with all of [issues]. If [issues] is empty, returns the result of [value] in a `Pass`.
///
/// The function calls [value] only if [issues] is empty.
Checked<T> passOrFail<T>(List<Issue> issues, T Function() value) =>
    issues.isEmpty ? Pass(value()) : Fail(Issues.of(issues.first, issues.skip(1)));

/// Returns [constraints] without the entries that have no value. A value of `null` or `false` has no value.
Map<String, Object?> withoutNulls(Map<String, Object?> constraints) => {
  for (final MapEntry(:key, :value) in constraints.entries)
    if (value != null && value != false) key: value,
};

/// Gives `false` if [issues] has more than the maximum number of issues. The maximum is the `maxIssues` of the
/// policy in [context].
///
/// If there are too many issues, the function keeps the first issues and adds one `TooManyIssues` at the end. A
/// composite rule must stop the parse when the function gives `false`.
bool capIssues(List<Issue> issues, ParseContext context) {
  final max = context.policy.maxIssues;
  if (issues.length <= max) return true;
  final kept = issues.where((issue) => issue.kind is! TooManyIssues).take(max).toList();
  issues
    ..clear()
    ..addAll(kept)
    ..add(Issue(TooManyIssues(max)));
  return false;
}
