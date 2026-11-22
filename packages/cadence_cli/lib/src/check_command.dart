/// The command `cadence check`.
library;

import 'dart:io';

import 'package:cadence_contract/cadence_contract.dart';
import 'package:path/path.dart' as p;

import 'app_runner.dart';
import 'cadence_config.dart';
import 'exit_codes.dart';
import 'issue_report.dart';
import 'lints.dart';
import 'runner_result.dart';
import 'suggest_issues.dart';

/// Runs `cadence check` for the [config] of the service in [directory], and gives the exit code.
///
/// The check does these steps:
///
/// 1. It builds the app with the tooling root.
/// 2. It runs the rules of `cadence_lints` on the code of the app (see `lintFolders`) with [lints].
/// 3. It compares the contract snapshots with their files.
/// 4. If [suggestIssues] is `true`, it finds the issue kinds that the handler of each endpoint can give, with
///    [finder]. Then it writes each kind that the endpoint does not document, and the line to add to `issues`.
/// 5. If [checkIssues] is `true`, it reads the `issues` and the `untested` of each endpoint. It compares them with
///    the issue coverage of the tests and with the kinds of step 4. Run `dart test` first: the strict `MkApp` writes
///    the coverage. Then it writes each finding. With [checkIssues], step 4 writes no separate lines.
/// 6. If [checkSamples] is `true`, it makes a sample request for each endpoint, and it runs `rulesAgreeProblems` of
///    `cadence_test` for each contract of a response. Then it writes each problem.
///
/// The suggestions of step 4 do not change the exit code, because the analysis can find a kind that the handler
/// never gives. The developer decides each line.
/// It writes every issue of the build, every finding of the rules and every changed snapshot to [out]. The check does
/// not change a snapshot.
///
/// The exit code is:
///
/// - [exitOk] if the app builds, no rule finds a problem, and each snapshot is current.
/// - [exitProblem] if one of these occurs:
///   - the build has issues;
///   - the namespace of `App.build` is not the `namespace` of `cadence.yaml`;
///   - a rule finds a problem, or the rules cannot run;
///   - a snapshot is missing or changed;
///   - the runner gives no result.
///
///   With [checkIssues] and [failOnIssues], it is also [exitProblem] if step 5 has a finding, or if there is no
///   coverage. With [checkSamples], it is also [exitProblem] if a request or a contract has a problem.
/// - [exitConfig] if a function of the configuration does not agree with its contract.
///
/// This method does not throw.
Future<int> check(
  CadenceConfig config, {
  required Directory directory,
  required AppRunner runner,
  required StringSink out,
  required StringSink err,
  LintRunner lints = runLints,
  bool suggestIssues = false,
  bool checkIssues = false,
  bool failOnIssues = false,
  bool checkSamples = false,
  IssueFinder finder = findIssues,
}) async {
  final (result, code) = await runRunner(
    'check',
    checkRunnerSource(config, samples: checkSamples),
    config,
    directory: directory,
    runner: runner,
    err: err,
  );
  if (result == null) return code;

  final issues = objectsOf(result['issues']);
  final warnings = objectsOf(result['warnings']);
  final snapshots = objectsOf(result['snapshots']);
  if (issues.isNotEmpty) {
    out.writeln('App.build found ${issues.length} issue(s):');
    writeIssues(out, issues);
    out.writeln('The app does not build, so the check did not compare the contract snapshots.');
  } else {
    out.writeln('App.build: the app builds.');
  }
  final built = result['namespace'];
  final given = config.namespace;
  final namespaceProblem = issues.isEmpty && built is String && given != null && built != given;
  if (namespaceProblem) {
    out.writeln(
      'The namespace of App.build is "$built", but the namespace of ${CadenceConfig.fileName} is '
      '"$given". Give the same value to App.build(namespace:) and to the key namespace, or remove the key.',
    );
  }
  if (warnings.isNotEmpty) {
    out.writeln('App.build gave ${warnings.length} warning(s):');
    writeIssues(out, warnings);
  }

  var lintProblems = 0;
  switch (await lints(lintFolders(directory))) {
    case Pass(value: final findings) when findings.isEmpty:
      out.writeln('cadence_lints: no findings.');
    case Pass(value: final findings):
      lintProblems = findings.length;
      out.writeln('cadence_lints found ${findings.length} problem(s):');
      for (final finding in findings) {
        out.writeln('  - $finding');
      }
    case Fail(:final issues):
      lintProblems = 1;
      out.writeln('cadence_lints could not run: ${issues.first.kind.code}.');
  }

  var stale = 0;
  for (final snapshot in snapshots) {
    final file = snapshot['file'];
    switch (snapshot['state']) {
      case 'current':
        out.writeln('Contract snapshot v${snapshot['version'] ?? '?'}: current (${file ?? 'no file'}).');
      case 'missing':
        stale++;
        out.writeln(
          'Contract snapshot v${snapshot['version'] ?? '?'}: there is no ${file ?? 'file'}. Run the contract tests to write it.',
        );
      default:
        stale++;
        final breaking = _texts(snapshot['breaking']);
        final nonBreaking = _texts(snapshot['nonBreaking']);
        out.writeln(
          'Contract snapshot v${snapshot['version'] ?? '?'}: ${file ?? 'the file'} is not current. '
          'Breaking changes: ${breaking.length}. Changes that are not breaking: ${nonBreaking.length}.',
        );
        for (final change in breaking) {
          out.writeln('  - breaking: $change');
        }
        for (final change in nonBreaking) {
          out.writeln('  - $change');
        }
    }
  }

  final sampleProblems = checkSamples && issues.isEmpty ? _samples(result['samples'], out) : 0;

  var issueFindings = 0;
  if (checkIssues && issues.isEmpty) {
    issueFindings = await _issues(directory, result, finder, out);
    if (!failOnIssues) issueFindings = 0;
  } else if (suggestIssues && issues.isEmpty) {
    await _suggest(directory, result['documented'], finder, out);
  }

  if (issues.isEmpty &&
      !namespaceProblem &&
      lintProblems == 0 &&
      stale == 0 &&
      issueFindings == 0 &&
      sampleProblems == 0) {
    out.writeln('cadence check: no issues.');
    return exitOk;
  }
  out.writeln(
    'cadence check: ${issues.length + (namespaceProblem ? 1 : 0)} build issue(s), $lintProblems lint problem(s), '
    '$stale snapshot(s) not current'
    '${issueFindings == 0 ? '' : ', $issueFindings issue finding(s)'}'
    '${sampleProblems == 0 ? '' : ', $sampleProblems sample problem(s)'}.',
  );
  return exitProblem;
}

/// Writes the result of `--samples` from the [samples] of the runner, and gives the number of problems.
int _samples(Object? samples, StringSink out) {
  final checked = objectsOf(samples);
  final failed = [
    for (final sample in checked)
      if (_texts(sample['problems']) case final problems when problems.isNotEmpty)
        (sample['name'] ?? 'a contract', problems),
  ];
  if (failed.isEmpty) {
    out.writeln('--samples: ${checked.length} request(s) and contract(s) agree with their rules.');
    return 0;
  }
  final count = failed.fold(0, (sum, entry) => sum + entry.$2.length);
  out.writeln('--samples found $count problem(s) in ${failed.length} of ${checked.length} request(s) and contract(s):');
  for (final (name, problems) in failed) {
    out.writeln('  $name:');
    for (final problem in problems) {
      out.writeln('    - $problem');
    }
  }
  return count;
}

List<String> _texts(Object? value) => [
  if (value is List<Object?>)
    for (final item in value) '${item ?? ''}',
];

/// Writes each kind that a handler can give and that its endpoint does not document, from the [documented] codes.
Future<void> _suggest(Directory directory, Object? documented, IssueFinder finder, StringSink out) async {
  switch (await finder(lintFolders(directory))) {
    case Fail(:final issues):
      out.writeln('--suggest-issues could not run: ${issues.first.kind.code}.');
    case Pass(value: final found):
      final codes = <String, Set<String>>{
        if (documented is Map<String, Object?>)
          for (final MapEntry(:key, :value) in documented.entries)
            key: {if (value is List<Object?>) ...value.whereType<String>()},
      };
      final missing = <String, FoundIssue>{
        for (final issue in found)
          if (codes[issue.endpoint] case final known? when !known.contains(issue.code))
            '${issue.endpoint} ${issue.code}': issue,
      };
      if (missing.isEmpty) {
        out.writeln('--suggest-issues: each endpoint documents the kinds that its handler can give.');
        return;
      }
      out.writeln('--suggest-issues found ${missing.length} kind(s) that an endpoint does not document:');
      for (final issue in missing.values) {
        final path = p.relative(issue.path, from: p.absolute(directory.path));
        out.writeln(
          '  - add ${issue.kind}.info to ${issue.endpoint}.issues (${issue.code}, made at $path:${issue.line})',
        );
      }
  }
}

/// Writes the report of `--issues` from the [result] of the runner, and gives the number of findings.
///
/// If there is no coverage, it tells the developer to run `dart test`, and gives 1.
Future<int> _issues(Directory directory, Map<String, Object?> result, IssueFinder finder, StringSink out) async {
  final coverage = readCoverage(directory);
  if (coverage == null) {
    out.writeln('--issues: there are no records of issue coverage in $coverageFolder. Run dart test first.');
    return 1;
  }
  final documented = _codes(result['documented']);
  final declared = _names(result['declared']);
  final untested = _names(result['untested']);
  final endpoints = {
    for (final MapEntry(:key, :value) in documented.entries)
      key: DeclaredIssues(declared: declared[key] ?? const {}, documented: value, untested: untested[key] ?? const {}),
  };
  final found = <FoundIssue>[];
  switch (await finder(lintFolders(directory))) {
    case Fail(:final issues):
      out.writeln('--issues: the analysis of the handlers could not run: ${issues.first.kind.code}.');
    case Pass(:final value):
      final base = p.absolute(directory.path);
      for (final issue in value) {
        found.add(
          FoundIssue(
            endpoint: issue.endpoint,
            kind: issue.kind,
            code: issue.code,
            path: p.relative(issue.path, from: base),
            line: issue.line,
          ),
        );
      }
  }
  final lines = issueReport(endpoints, coverage, found);
  if (lines.isEmpty) {
    out.writeln('--issues: the issues of each endpoint agree with the tests and the handlers.');
    return 0;
  }
  out.writeln('--issues found ${lines.length} problem(s) in the issues of the endpoints:');
  for (final line in lines) {
    out.writeln('  - $line');
  }
  return lines.length;
}

Map<String, Set<String>> _codes(Object? value) => {
  if (value is Map<String, Object?>)
    for (final MapEntry(:key, value: codes) in value.entries)
      key: {if (codes is List<Object?>) ...codes.whereType<String>()},
};

Map<String, Map<String, String>> _names(Object? value) => {
  if (value is Map<String, Object?>)
    for (final MapEntry(:key, value: names) in value.entries)
      key: {
        if (names is Map<String, Object?>)
          for (final MapEntry(key: code, value: name) in names.entries)
            if (name is String) code: name,
      },
};
