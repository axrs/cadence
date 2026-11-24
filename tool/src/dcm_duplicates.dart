/// The copies of code that `dcm check-code-duplication` finds, and their comparison with the baseline.
library;

/// One copy that DCM found in a scope.
///
/// The key of a copy has the scope, the two files and the name of the member. It has no line numbers. Thus an entry
/// of the baseline stays correct when other code of the two files changes.
final class DcmDuplicate {
  /// Makes the copy of the member [name] in [first] and [second], which DCM found in the [scope].
  const DcmDuplicate({
    required this.scope,
    required this.first,
    required this.second,
    required this.kind,
    required this.name,
  });

  /// The name of the scope, for example `packages/*/lib`.
  final String scope;

  /// The path of the first file, with `/` between the folders.
  final String first;

  /// The path of the second file, with `/` between the folders.
  final String second;

  /// The kind of the member, for example `method` or `function`.
  final String kind;

  /// The name of the member, as DCM writes it.
  final String name;

  /// The entry of the copy in its scope of the baseline.
  String get entry => '$first | $second | $kind $name';

  @override
  String toString() => '$scope: $entry';
}

/// The result of one run of DCM in a scope: the copies, or the problem that stops the check.
typedef DcmDuplicateRun = ({List<DcmDuplicate> found, String? problem});

/// The baseline: for each scope, the entries of the kept copies, in order.
typedef DcmDuplicateBaseline = Map<String, List<String>>;

/// The result of a comparison with the baseline.
typedef DcmDuplicateComparison = ({List<String> added, List<String> stale});

final _escape = RegExp(r'\x1B\[[0-9;]*[A-Za-z]');
final _copy = RegExp(r'^\S+\s+(\S+):\d+:\d+ has a duplicate (\w+) (.+) at (\S+):\d+:\d+\s*$');
final _total = RegExp(r'total code duplications - (\d+)');
final _none = RegExp('no code duplications found');
final _progress = RegExp('Analyzing code duplications');
final _limit = RegExp(r'Unable to show (\d+) found issues');

/// Reads the console output of `dcm check-code-duplication --concise` that ran in the [scope].
///
/// The function removes the colors of the console and the lines of progress. It accepts each character as the
/// bullet of a copy, because the codec of a console can change the bullet. It gives a problem, and no copies, if
/// the output does not show all the copies. For example, the license limits the lines that one run analyses.
DcmDuplicateRun parseDcmDuplicates(String scope, String output) {
  final lines = _lines(output);
  final found = [for (final line in lines) ?_parse(scope, line)];
  final problem = _problem(scope, lines, found.length);
  return problem == null ? (found: found, problem: null) : (found: const [], problem: problem);
}

List<String> _lines(String output) => [
  for (final line in output.replaceAll(_escape, '').split(RegExp('\r?\n|\r')))
    if (line.trim().isNotEmpty && !_progress.hasMatch(line)) line,
];

DcmDuplicate? _parse(String scope, String line) {
  final match = _copy.firstMatch(line);
  if (match == null) return null;
  return DcmDuplicate(
    scope: scope,
    first: _path(match.group(1)),
    second: _path(match.group(4)),
    kind: match.group(2) ?? '',
    name: match.group(3) ?? '',
  );
}

String _path(String? path) => (path ?? '').replaceAll(r'\', '/');

String? _problem(String scope, List<String> lines, int count) {
  final text = lines.join('\n');
  if (_limit.firstMatch(text) case final limit?) {
    return '$scope: DCM did not show ${limit.group(1) ?? 'the'} copies, because the scope has more lines than the license '
        'allows. Make the scope smaller.';
  }
  if (_none.hasMatch(text)) return count == 0 ? null : '$scope: DCM found no copies, but the output has $count.';
  final total = int.tryParse(_total.firstMatch(text)?.group(1) ?? '');
  if (total == null) return '$scope: the output of DCM has no total. DCM did not complete the check:\n$text';
  return total == count ? null : '$scope: DCM found $total copies, but the script read $count.';
}

/// Gives the baseline of the copies that were [found], with the scopes and the entries in order.
DcmDuplicateBaseline dcmDuplicateBaseline(List<DcmDuplicate> found) {
  final scopes = {for (final copy in found) copy.scope}.toList()..sort();
  return {
    for (final scope in scopes)
      scope: [for (final copy in found.where((each) => each.scope == scope)) copy.entry]..sort(),
  };
}

/// Reads the baseline from the decoded [json].
DcmDuplicateBaseline readDcmDuplicateBaseline(Object? json) => {
  for (final MapEntry(key: scope, :value) in (json! as Map<String, Object?>).entries)
    scope: [for (final entry in value! as List<Object?>) entry! as String],
};

/// Compares the copies that were [found] with the [baseline].
///
/// `added` has a line for each copy that the baseline does not have. `stale` has a line for each entry of the
/// baseline that has no copy now. The baseline can have an entry two times, if one pair of files has two copies with
/// the same name.
DcmDuplicateComparison compareDcmDuplicates(DcmDuplicateBaseline baseline, List<DcmDuplicate> found) {
  final now = _count(dcmDuplicateBaseline(found));
  final before = _count(baseline);
  return (added: _missing(now, before), stale: _missing(before, now));
}

Map<String, int> _count(DcmDuplicateBaseline baseline) {
  final counts = <String, int>{};
  for (final MapEntry(key: scope, value: entries) in baseline.entries) {
    for (final entry in entries) {
      counts.update('$scope: $entry', (count) => count + 1, ifAbsent: () => 1);
    }
  }
  return counts;
}

List<String> _missing(Map<String, int> from, Map<String, int> other) => [
  for (final MapEntry(key: line, value: count) in from.entries)
    for (var index = other[line] ?? 0; index < count; index++) line,
]..sort();
