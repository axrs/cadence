/// Checks the functions of `packages/*/lib` for the rules of `GUIDELINES.md` that the analyzer can measure.
///
/// The rules are in `src/style_rules.dart`. The baseline `tool/style_baseline.json` gives, for each file and each
/// function, the value of each rule that the function does not obey. A function has a qualified name, for example
/// `App.build`. Thus an entry stays correct when other code of the file changes. The script measures the functions
/// again and compares them with the baseline:
///
/// - If a function is not in the baseline, or its value is larger, the script writes the function and fails.
/// - If an entry of the baseline has no finding now, the entry is stale and the script fails. Then run the script
///   with `--update` to remove it, so that the baseline only gets smaller.
///
/// Run it with `task style`, or `dart run tool/check_style.dart [--update]` at the root.
library;

import 'dart:convert';
import 'dart:io';

import 'src/style_rules.dart';

/// The file of the baseline.
const kStyleBaseline = 'tool/style_baseline.json';

void main(List<String> args) {
  final findings = styleFindingsIn(Directory.current);
  stdout.write(styleReport(findings));
  final baselineFile = File(kStyleBaseline);
  if (args.contains('--update')) {
    _write(baselineFile, countStyle(findings));
    stdout.writeln('Wrote ${findings.length} findings to $kStyleBaseline.');
    return;
  }
  final baseline = baselineFile.existsSync() ? readStyleBaseline(jsonDecode(baselineFile.readAsStringSync())) : null;
  final (:added, :stale, :smaller) = compareStyle(baseline ?? const {}, findings);
  _list(added, 'The style check found functions that are not in the baseline. Make them smaller, or split them.');
  _list(stale, 'Some entries of the baseline are stale. Run "task style -- --update" to remove them.');
  for (final line in smaller) {
    stdout.writeln('Smaller than the baseline: $line');
  }
  if (added.isEmpty && stale.isEmpty) stdout.writeln('The functions agree with the baseline.');
  exitCode = added.isEmpty && stale.isEmpty ? 0 : 1;
}

void _write(File file, StyleCounts counts) =>
    file.writeAsStringSync('${const JsonEncoder.withIndent('  ').convert(counts)}\n');

void _list(List<String> lines, String problem) {
  if (lines.isEmpty) return;
  lines.forEach(stderr.writeln);
  stderr.writeln(problem);
}
