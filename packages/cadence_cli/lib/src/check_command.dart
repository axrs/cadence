/// The command `cadence check`.
library;

import 'dart:io';

import 'package:cadence_contract/cadence_contract.dart';
import 'package:path/path.dart' as p;

import 'app_runner.dart';
import 'cadence_config.dart';
import 'exit_codes.dart';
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
///
/// The suggestions of step 4 do not change the exit code, because the analysis can find a kind that the handler
/// never gives. The developer decides each line.
/// It writes every issue of the build, every finding of the rules and every changed snapshot to [out]. The check does
/// not change a snapshot.
///
/// The exit code is:
///
/// - [exitOk] if the app builds, no rule finds a problem, and each snapshot is current.
/// - [exitProblem] if the build has issues, a rule finds a problem, the rules cannot run, a snapshot is missing or
///   changed, or the runner gives no result.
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
  IssueFinder finder = findIssues,
}) async {
  final (result, code) = await runRunner(
    'check',
    checkRunnerSource(config),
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
        out.writeln('Contract snapshot v${snapshot['version']}: current ($file).');
      case 'missing':
        stale++;
        out.writeln(
          'Contract snapshot v${snapshot['version']}: there is no $file. Run the contract tests to write it.',
        );
      default:
        stale++;
        final breaking = _texts(snapshot['breaking']);
        final nonBreaking = _texts(snapshot['nonBreaking']);
        out.writeln(
          'Contract snapshot v${snapshot['version']}: $file is not current. '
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

  if (suggestIssues && issues.isEmpty) {
    await _suggest(directory, result['documented'], finder, out);
  }

  if (issues.isEmpty && lintProblems == 0 && stale == 0) {
    out.writeln('cadence check: no issues.');
    return exitOk;
  }
  out.writeln(
    'cadence check: ${issues.length} build issue(s), $lintProblems lint problem(s), '
    '$stale snapshot(s) not current.',
  );
  return exitProblem;
}

List<String> _texts(Object? value) => [
  if (value is List<Object?>)
    for (final item in value) '$item',
];

/// Writes each kind that a handler can give and that its endpoint does not document, from the [documented] codes.
Future<void> _suggest(Directory directory, Object? documented, IssueFinder finder, StringSink out) async {
  final codes = <String, Set<String>>{
    if (documented is Map<String, Object?>)
      for (final MapEntry(:key, :value) in documented.entries)
        key: {if (value is List<Object?>) ...value.whereType<String>()},
  };
  switch (await finder(lintFolders(directory))) {
    case Fail(:final issues):
      out.writeln('--suggest-issues could not run: ${issues.first.kind.code}.');
    case Pass(value: final found):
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
