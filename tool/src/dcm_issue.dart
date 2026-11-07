/// The issues of a DCM console report, and their comparison with the baseline.
library;

/// One issue of DCM.
final class DcmIssue {
  /// Makes the issue of the [rule] at the [line] of the [file].
  const DcmIssue(this.file, this.line, this.rule, this.message);

  /// The path of the file, with `/` between the folders.
  final String file;

  /// The line of the issue. The first line is 1.
  final int line;

  /// The name of the rule, for example `avoid-unsafe-collection-methods`.
  final String rule;

  /// The message of DCM.
  final String message;
}

/// The counts of the issues: for each file, the number of issues of each rule.
typedef DcmCounts = Map<String, Map<String, int>>;

final _escape = RegExp(r'\x1B\[[0-9;]*[A-Za-z]');
final _head = RegExp(r'^([A-Z]+)\s+(\S.*)$');
final _at = RegExp(r'^\s+at (.+):(\d+):(\d+)\s*$');
final _rule = RegExp(r'^\s+([a-z0-9-]+) : https://dcm\.dev/');

/// Whether the console [report] of a shell tells that the command `dcm` does not exist.
///
/// On Windows, the script starts DCM in a shell. If `dcm` is not on the `PATH`, the shell writes an error, and the
/// report has no issues. Then the script must not tell the person that the issues of the baseline are fixed.
bool dcmMissing(String report) =>
    RegExp(r"'dcm' is not recognized|dcm: (command )?not found|dcm: No such file").hasMatch(report);

/// Whether the console [report] tells that DCM did not complete the analysis.
bool dcmFailed(String report) => RegExp('Oops|not available for your license|Unhandled exception').hasMatch(report);

/// Reads the issues of the console [report] of `dcm analyze`.
///
/// Each issue has three lines: the severity and the message, then `at <file>:<line>:<column>`, then
/// `<rule> : <link>`. The function removes the colors of the console. The license of DCM gives no JSON report.
List<DcmIssue> parseDcmReport(String report) {
  final lines = report.replaceAll(_escape, '').split(RegExp('\r?\n|\r'));
  final issues = <DcmIssue>[];
  for (var index = 0; index + 2 < lines.length; index++) {
    final head = _head.firstMatch(lines.elementAtOrNull(index) ?? '');
    final at = _at.firstMatch(lines.elementAtOrNull(index + 1) ?? '');
    final rule = _rule.firstMatch(lines.elementAtOrNull(index + 2) ?? '');
    if (head == null || at == null || rule == null) continue;
    issues.add(
      DcmIssue(
        (at.group(1) ?? '').replaceAll(r'\', '/'),
        int.parse(at.group(2) ?? '0'),
        rule.group(1) ?? '',
        head.group(2) ?? '',
      ),
    );
  }
  return issues;
}

/// Gives the counts of the [issues], with the files and the rules in order.
DcmCounts countDcmIssues(List<DcmIssue> issues) {
  final counts = <String, Map<String, int>>{};
  for (final issue in issues) {
    final rules = counts.putIfAbsent(issue.file, () => {});
    rules[issue.rule] = (rules[issue.rule] ?? 0) + 1;
  }
  return {
    for (final file in counts.keys.toList()..sort())
      file: {for (final rule in counts[file]!.keys.toList()..sort()) rule: counts[file]![rule]!},
  };
}

/// The result of a comparison with the baseline.
typedef DcmComparison = ({List<String> added, List<String> fixed});

/// Compares the [counts] of now with the [baseline].
///
/// `added` has a line for each file and rule with more issues than the baseline, and a line for each of its issues.
/// `fixed` has a line for each file and rule with fewer issues: the baseline must then become smaller.
DcmComparison compareDcm(DcmCounts counts, DcmCounts baseline, List<DcmIssue> issues) {
  final added = <String>[];
  final fixed = <String>[];
  final files = {...counts.keys, ...baseline.keys}.toList()..sort();
  for (final file in files) {
    final now = counts[file] ?? const {};
    final before = baseline[file] ?? const {};
    for (final rule in {...now.keys, ...before.keys}.toList()..sort()) {
      final nowCount = now[rule] ?? 0;
      final beforeCount = before[rule] ?? 0;
      if (nowCount > beforeCount) {
        added.add('$file: $rule has $nowCount issues, and the baseline has $beforeCount.');
        for (final issue in issues.where((each) => each.file == file && each.rule == rule)) {
          added.add('  $file:${issue.line}: ${issue.message} ($rule)');
        }
      } else if (nowCount < beforeCount) {
        fixed.add('$file: $rule has $nowCount issues, and the baseline has $beforeCount.');
      }
    }
  }
  return (added: added, fixed: fixed);
}
