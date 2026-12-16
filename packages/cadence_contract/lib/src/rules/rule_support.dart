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
  null => .nullValue,
  bool() => .boolean,
  int() || BigInt() => .integer,
  double() => .number,
  String() || DataTimestamp() || DataDecimal() => .string,
  DataBytes() || DataFile() => .bytes,
  List<Object?>() => .array,
  _ => .object,
};

/// Returns a `Fail` with a `TypeMismatch` for [data]. The issue records [data] as the received value.
Fail<T> mismatch<T>(DataType expected, Object? data) => .new(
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
        TooSmall(Bound(measure: .value, limit: min)),
        received: Recorded(received),
      ),
    );
  }
  if (max != null && value > max) {
    issues.add(
      Issue(
        TooLarge(Bound(measure: .value, limit: max)),
        received: Recorded(received),
      ),
    );
  }
}

/// Returns a `Fail` with all of [issues]. If [issues] is empty, returns the result of [value] in a `Pass`.
///
/// The function calls [value] only if [issues] is empty.
Checked<T> passOrFail<T>(List<Issue> issues, T Function() value) => switch (Issues.tryOf(issues)) {
  final found? => Fail(found),
  null => Pass(value()),
};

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
bool capIssues(ParseContext context, List<Issue> issues) {
  final max = context.policy.maxIssues;
  if (issues.length <= max) return true;
  final kept = issues.where((issue) => issue.kind is! TooManyIssues).take(max).toList();
  issues
    ..clear()
    ..addAll(kept)
    ..add(Issue(TooManyIssues(max)));
  return false;
}

/// Gives `true` if [issues] is at the cap, so that `capIssues` drops each issue that comes after.
///
/// A list is at the cap after `capIssues` gave `false` for it. A reader at the cap does not parse the next values,
/// because their issues are not kept.
bool isCapped(List<Issue> issues, ParseContext context) => issues.length > context.policy.maxIssues;

/// Gives the key in [known] that is nearest to [key], if its edit distance is 2 or less. Otherwise gives `null`.
///
/// If two keys have the same distance, the function gives the first key.
String? nearestKey(Iterable<String> known, String key) {
  String? best;
  var bestDistance = 3;
  for (final candidate in known) {
    final distance = _distance(key, candidate, bestDistance);
    if (distance < bestDistance) {
      best = candidate;
      bestDistance = distance;
    }
  }
  return best;
}

/// The Levenshtein distance between [a] and [b]. If the distance is [limit] or more, gives [limit].
int _distance(String a, String b, int limit) {
  if ((a.length - b.length).abs() >= limit) return limit;
  var previous = List.generate(b.length + 1, (i) => i);
  for (var i = 1; i <= a.length; i++) {
    final current = List.filled(b.length + 1, 0)..[0] = i;
    for (var j = 1; j <= b.length; j++) {
      final cost = a.codeUnitAt(i - 1) == b.codeUnitAt(j - 1) ? 0 : 1;
      // The loop keeps the index in the range of the list.
      // ignore: avoid-unsafe-collection-methods
      final best = [previous[j] + 1, current[j - 1] + 1, previous[j - 1] + cost].reduce((x, y) => x < y ? x : y);
      current[j] = best;
    }
    previous = current;
  }
  // The loop keeps the index in the range of the list.
  // ignore: avoid-unsafe-collection-methods
  return previous[b.length] < limit ? previous[b.length] : limit;
}

/// Gives what the issue of an outer rule keeps of the [data] that the [description] parsed.
///
/// An outer rule, for example `Refined` or the check of duplicates of `Many`, records the value outside the
/// `SensitiveField` of an inner rule. Thus:
///
/// * A map or a list is not recorded, because it can hold a sensitive field.
/// * A value of a sensitive rule keeps only the length of its text, as `SensitiveField` does.
/// * Each other value is recorded.
Received keptValue(SchemaDescription description, Object? data) => switch (data) {
  Map() || List() => const Unrecorded(),
  final String text when _sensitive(description) => Redacted(length: text.length),
  _ when _sensitive(description) => const Redacted(),
  _ => Recorded(data),
};

/// Whether the [description] is of a sensitive rule.
bool _sensitive(SchemaDescription description) => description.constraints['sensitive'] == true;
