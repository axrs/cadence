/// Lints the code with DCM and finds copies of code. It fails if there is an issue or a copy that a baseline does
/// not have.
///
/// The rules are the presets in the `dcm` section of `analysis_options.yaml`. DCM runs only on a local machine, and
/// only when a person asks for it. `task check` does not run it. CI never runs it, because CI has no license.
///
/// The baseline `tool/dcm_baseline.json` gives, for each file, the number of issues of each rule. The script counts
/// the issues again and compares the counts:
///
/// - If a file has more issues of a rule than the baseline, the script writes these issues and fails.
/// - If a file has fewer issues of a rule, the script fails, so that the baseline only gets smaller.
///
/// Then the script runs `dcm check-code-duplication` in scopes, because the license limits the lines of one run:
///
/// - the `lib` folders of all the packages together, to find a copy across packages;
/// - the `test` folder of each package alone;
/// - the `lib` folders of the examples together, but not the steps of the tutorial. Each step repeats the code of
///   the step before it on purpose.
///
/// The baseline `tool/dcm_duplicates_baseline.json` gives, for each scope, the two files and the name of each kept
/// copy. A new copy fails. An entry with no copy now is stale and fails, so that the baseline only gets smaller.
///
/// Run `task lint -- --update` to write the two baselines again. Run it with `task lint`, or
/// `dart run tool/check_dcm.dart [--update]` at the root.
library;

import 'dart:convert';
import 'dart:io';

import 'src/dcm_duplicates.dart';
import 'src/dcm_issue.dart';

/// The folders that DCM lints.
const kDcmFolders = ['packages', 'examples', 'documentation/samples', 'tool'];

/// The file of the baseline of the issues.
const kDcmBaseline = 'tool/dcm_baseline.json';

/// The file of the baseline of the copies.
const kDcmDuplicatesBaseline = 'tool/dcm_duplicates_baseline.json';

// DCM writes UTF-8, also on Windows. The default codec of the console on Windows changes the bullet of each copy.
const _utf8 = Utf8Codec(allowMalformed: true);

// The steps of the tutorial repeat the code of the step before them on purpose. The check of the copies skips them.
const _tutorial = 'examples/tutorial/';

const _missing = 'DCM is not installed. Install it from https://dcm.dev, and activate a license.';

Future<void> main(List<String> args) async {
  final update = args.contains('--update');
  final linted = await _lint(update);
  final checked = await _duplicates(update);
  exitCode = linted && checked ? 0 : 1;
}

/// Runs `dcm` with the [arguments], and gives the output of the console, or null if DCM is not installed.
Future<String?> _dcm(List<String> arguments) async {
  stdout.writeln('> dcm ${arguments.join(' ')}');
  try {
    final run = await Process.run(
      'dcm',
      arguments,
      runInShell: Platform.isWindows,
      stdoutEncoding: _utf8,
      stderrEncoding: _utf8,
    );
    final report = '${run.stdout}\n${run.stderr}';
    return dcmMissing(report) ? null : report;
  } on ProcessException {
    return null;
  }
}

Future<bool> _lint(bool update) async {
  final report = await _dcm(['analyze', ...kDcmFolders, '--no-congratulate']);
  if (report == null) return _fail(_missing);
  if (dcmFailed(report)) return _fail('$report\nDCM did not complete the analysis.');
  final issues = parseDcmReport(report);
  return update ? _writeIssues(issues) : _compareIssues(issues);
}

bool _writeIssues(List<DcmIssue> issues) {
  final counts = countDcmIssues(issues);
  _writeJson(kDcmBaseline, counts);
  stdout.writeln('Wrote ${issues.length} issues in ${counts.length} files to $kDcmBaseline.');
  return true;
}

bool _compareIssues(List<DcmIssue> issues) {
  final baseline = _readJson(kDcmBaseline, _readCounts) ?? <String, Map<String, int>>{};
  final total = baseline.values.expand((rules) => rules.values).fold(0, (sum, count) => sum + count);
  stdout.writeln('DCM found ${issues.length} issues. The baseline has $total.');
  final (:added, :fixed) = compareDcm(countDcmIssues(issues), baseline, issues);
  final noAdded = _report(
    added,
    'DCM found issues that are not in the baseline. Fix them. Do not add them to the baseline.',
  );
  final noFixed = _report(
    fixed,
    'Some issues of the baseline are fixed. Run "task lint -- --update" to make the baseline smaller.',
  );
  return noAdded && noFixed;
}

Future<bool> _duplicates(bool update) async {
  final runs = <DcmDuplicateRun>[];
  for (final (scope, folders) in _scopes()) {
    final output = await _dcm(['check-code-duplication', '--concise', ...folders]);
    runs.add(output == null ? (found: const [], problem: _missing) : parseDcmDuplicates(scope, output));
  }
  final problems = {for (final run in runs) ?run.problem};
  if (problems.isNotEmpty) return _fail('${problems.join('\n')}\nThe check of the copies did not complete.');
  final found = [for (final run in runs) ...run.found];
  return update ? _writeDuplicates(found) : _compareDuplicates(found);
}

bool _writeDuplicates(List<DcmDuplicate> found) {
  _writeJson(kDcmDuplicatesBaseline, dcmDuplicateBaseline(found));
  stdout.writeln('Wrote ${found.length} copies to $kDcmDuplicatesBaseline.');
  return true;
}

bool _compareDuplicates(List<DcmDuplicate> found) {
  final baseline = _readJson(kDcmDuplicatesBaseline, readDcmDuplicateBaseline) ?? {};
  final total = baseline.values.fold(0, (sum, entries) => sum + entries.length);
  stdout.writeln('DCM found ${found.length} copies. The baseline has $total.');
  final (:added, :stale) = compareDcmDuplicates(baseline, found);
  final noAdded = _report(added, 'DCM found copies that are not in the baseline. Hoist them into a shared package.');
  final noStale = _report(stale, 'Some copies of the baseline are removed. Run "task lint -- --update".');
  return noAdded && noStale;
}

/// Gives the scopes of the check of the copies: the name of each scope and its folders.
List<(String, List<String>)> _scopes() => [
  ('packages/*/lib', _folders('packages', 'lib')),
  for (final test in _folders('packages', 'test')) (test, [test]),
  (
    'examples/*/lib',
    [
      for (final folder in [..._folders('examples', 'lib'), ..._folders('examples/*', 'lib')])
        if (!folder.startsWith(_tutorial)) folder,
    ],
  ),
];

/// Gives the [name] folder of each package in the [parent] folders, in order. A `*` in [parent] is one level.
List<String> _folders(String parent, String name) {
  final parents = parent.endsWith('/*') ? _children(parent.substring(0, parent.length - 2)) : [parent];
  return [
    for (final folder in parents.expand(_children))
      if (File('$folder/pubspec.yaml').existsSync() && Directory('$folder/$name').existsSync()) '$folder/$name',
  ]..sort();
}

List<String> _children(String parent) => [
  for (final child in Directory(parent).listSync().whereType<Directory>()) child.path.replaceAll(r'\', '/'),
]..sort();

bool _report(List<String> lines, String problem) {
  if (lines.isEmpty) return true;
  lines.forEach(stdout.writeln);
  return _fail(problem);
}

bool _fail(String problem) {
  stderr.writeln(problem);
  return false;
}

void _writeJson(String path, Object json) =>
    File(path).writeAsStringSync('${const JsonEncoder.withIndent('  ').convert(json)}\n');

T? _readJson<T>(String path, T Function(Object? json) read) {
  final file = File(path);
  return file.existsSync() ? read(jsonDecode(file.readAsStringSync())) : null;
}

DcmCounts _readCounts(Object? json) => {
  for (final MapEntry(key: file, :value) in (json! as Map<String, Object?>).entries)
    file: {
      for (final MapEntry(key: rule, value: count) in (value! as Map<String, Object?>).entries) rule: count! as int,
    },
};
