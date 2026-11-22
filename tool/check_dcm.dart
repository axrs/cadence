/// Lints the code with DCM, and fails if there is an issue that the baseline does not have.
///
/// The rules are the presets in the `dcm` section of `analysis_options.yaml`. DCM runs only on a local machine, and
/// only when a person asks for it. `task check` does not run it. CI never runs it, because CI has no license. The
/// baseline `tool/dcm_baseline.json` gives, for each file, the number of issues of each rule. The script counts the
/// issues again and compares the counts:
///
/// - If a file has more issues of a rule than the baseline, the script writes these issues and fails.
/// - If a file has fewer issues of a rule, the script fails, so that the baseline only gets smaller. Then run the
///   script with `--update` to write the new counts.
///
/// Run it with `task lint`, or `dart run tool/check_dcm.dart [--update]` at the root.
library;

import 'dart:convert';
import 'dart:io';

import 'src/dcm_issue.dart';

/// The folders that DCM lints.
const kDcmFolders = ['packages', 'examples', 'documentation/samples', 'tool'];

/// The file of the baseline.
const kDcmBaseline = 'tool/dcm_baseline.json';

Future<void> main(List<String> args) async {
  final update = args.contains('--update');
  stdout.writeln('> dcm analyze ${kDcmFolders.join(' ')}');
  final ProcessResult run;
  try {
    run = await Process.run('dcm', ['analyze', ...kDcmFolders, '--no-congratulate'], runInShell: Platform.isWindows);
  } on ProcessException {
    stderr.writeln('DCM is not installed. Install it from https://dcm.dev, and activate a license.');
    exitCode = 1;
    return;
  }
  final report = '${run.stdout}\n${run.stderr}';
  if (dcmMissing(report)) {
    stderr.writeln('DCM is not installed. Install it from https://dcm.dev, and activate a license.');
    exitCode = 1;
    return;
  }
  if (dcmFailed(report)) {
    stderr
      ..writeln(report)
      ..writeln('DCM did not complete the analysis.');
    exitCode = 1;
    return;
  }
  final issues = parseDcmReport(report);
  final counts = countDcmIssues(issues);
  final baselineFile = File(kDcmBaseline);
  if (update) {
    baselineFile.writeAsStringSync('${const JsonEncoder.withIndent('  ').convert(counts)}\n');
    stdout.writeln('Wrote ${issues.length} issues in ${counts.length} files to $kDcmBaseline.');
    return;
  }
  final baseline = baselineFile.existsSync() ? _read(baselineFile.readAsStringSync()) : <String, Map<String, int>>{};
  final total = baseline.values.expand((rules) => rules.values).fold(0, (sum, count) => sum + count);
  stdout.writeln('DCM found ${issues.length} issues. The baseline has $total.');
  final (:added, :fixed) = compareDcm(counts, baseline, issues);
  added.forEach(stdout.writeln);
  if (added.isNotEmpty) {
    stderr.writeln('DCM found issues that are not in the baseline. Fix them. Do not add them to the baseline.');
  }
  fixed.forEach(stdout.writeln);
  if (fixed.isNotEmpty) {
    stderr.writeln('Some issues of the baseline are fixed. Run "task lint -- --update" to make the baseline smaller.');
  }
  exitCode = added.isEmpty && fixed.isEmpty ? 0 : 1;
}

DcmCounts _read(String json) => {
  for (final MapEntry(key: file, :value) in (jsonDecode(json) as Map<String, Object?>).entries)
    file: {
      for (final MapEntry(key: rule, value: count) in (value! as Map<String, Object?>).entries) rule: count! as int,
    },
};
