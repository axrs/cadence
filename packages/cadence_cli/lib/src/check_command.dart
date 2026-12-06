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

part 'check_issues.dart';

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
    config,
    'check',
    checkRunnerSource(config, samples: checkSamples),
    directory: directory,
    runner: runner,
    err: err,
  );
  if (result == null) return code;
  final run = _CheckRun(out, result, directory: directory);
  final counts = (
    build: run.build(config.namespace),
    lints: await run.lints(lints),
    stale: run.snapshots(),
    samples: checkSamples && run.builds ? _samples(out, result['samples']) : 0,
    findings: await run.findings(finder, (check: checkIssues, suggest: suggestIssues, fail: failOnIssues)),
  );
  return _summary(out, counts);
}

/// The numbers of the problems that `cadence check` found, for each part of the check.
typedef _Counts = ({int build, int lints, int stale, int samples, int findings});

/// Writes the last line of `cadence check` from the [counts], and gives the exit code.
int _summary(StringSink out, _Counts counts) {
  if ([counts.build, counts.lints, counts.stale, counts.samples, counts.findings].every((count) => count == 0)) {
    out.writeln('cadence check: no issues.');
    return exitOk;
  }
  out.writeln(
    'cadence check: ${counts.build} build issue(s), ${counts.lints} lint problem(s), '
    '${counts.stale} snapshot(s) not current'
    '${counts.findings == 0 ? '' : ', ${counts.findings} issue finding(s)'}'
    '${counts.samples == 0 ? '' : ', ${counts.samples} sample problem(s)'}.',
  );
  return exitProblem;
}

/// The parts of one `cadence check`. Each part writes its report, and gives the number of its problems.
final class _CheckRun {
  _CheckRun(this.out, this.result, {required this.directory}) : issues = objectsOf(result['issues']);

  /// The output of the report.
  final StringSink out;

  /// The result of the runner.
  final Map<String, Object?> result;

  /// The folder of the service.
  final Directory directory;

  /// The issues of `App.build`.
  final List<Map<String, Object?>> issues;

  /// Whether the app builds.
  bool get builds => issues.isEmpty;

  /// Writes the issues and the warnings of `App.build`. Compares the namespace of the app with the [given] namespace.
  int build(String? given) {
    _writeBuild();
    final built = result['namespace'];
    final namespaceProblem = builds && built is String && given != null && built != given;
    if (namespaceProblem) {
      out.writeln(
        'The namespace of App.build is "$built", but the namespace of ${CadenceConfig.fileName} is '
        '"$given". Give the same value to App.build(namespace:) and to the key namespace, or remove the key.',
      );
    }
    final warnings = objectsOf(result['warnings']);
    if (warnings.isNotEmpty) {
      out.writeln('App.build gave ${warnings.length} warning(s):');
      writeIssues(out, warnings);
    }
    return issues.length + (namespaceProblem ? 1 : 0);
  }

  /// Writes whether the app builds, with its issues.
  void _writeBuild() {
    if (builds) {
      out.writeln('App.build: the app builds.');
      return;
    }
    out.writeln('App.build found ${issues.length} issue(s):');
    writeIssues(out, issues);
    out.writeln('The app does not build, so the check did not compare the contract snapshots.');
  }

  /// Runs the [runLints] on the folders of the service, and writes the findings.
  Future<int> lints(LintRunner runLints) async {
    switch (await runLints(lintFolders(directory))) {
      case Pass(value: final findings) when findings.isEmpty:
        out.writeln('cadence_lints: no findings.');
        return 0;
      case Pass(value: final findings):
        out.writeln('cadence_lints found ${findings.length} problem(s):');
        for (final finding in findings) {
          out.writeln('  - $finding');
        }
        return findings.length;
      case Fail(:final issues):
        out.writeln('cadence_lints could not run: ${issues.first.kind.code}.');
        return 1;
    }
  }

  /// Writes the state of each contract snapshot, and gives the number of snapshots that are not current.
  int snapshots() {
    var stale = 0;
    for (final snapshot in objectsOf(result['snapshots'])) {
      if (!_snapshot(snapshot)) stale++;
    }
    return stale;
  }

  /// Writes the state of the [snapshot], and gives whether it is current.
  bool _snapshot(Map<String, Object?> snapshot) {
    final file = snapshot['file'];
    final version = 'Contract snapshot v${snapshot['version'] ?? '?'}';
    switch (snapshot['state']) {
      case 'current':
        out.writeln('$version: current (${file ?? 'no file'}).');
        return true;
      case 'missing':
        out.writeln('$version: there is no ${file ?? 'file'}. Run the contract tests to write it.');
        return false;
      default:
        _writeChanges('$version: ${file ?? 'the file'} is not current.', snapshot);
        return false;
    }
  }

  /// Writes the [title], and then the changes of the [snapshot] that is not current.
  void _writeChanges(String title, Map<String, Object?> snapshot) {
    final breaking = textsOf(snapshot['breaking']);
    final nonBreaking = textsOf(snapshot['nonBreaking']);
    out.writeln(
      '$title Breaking changes: ${breaking.length}. Changes that are not breaking: ${nonBreaking.length}.',
    );
    for (final change in breaking) {
      out.writeln('  - breaking: $change');
    }
    for (final change in nonBreaking) {
      out.writeln('  - $change');
    }
  }

  /// Runs `--issues` or `--suggest-issues`, as the [options] ask. Gives the number of findings that fail the check.
  Future<int> findings(IssueFinder finder, ({bool check, bool suggest, bool fail}) options) async {
    if (!builds) return 0;
    if (options.check) {
      final found = await _issues(finder, out, result, directory: directory);
      return options.fail ? found : 0;
    }
    if (options.suggest) await _suggest(finder, out, result['documented'], directory: directory);
    return 0;
  }
}

/// Writes the result of `--samples` from the [samples] of the runner, and gives the number of problems.
int _samples(StringSink out, Object? samples) {
  final checked = objectsOf(samples);
  final failed = [
    for (final sample in checked)
      if (textsOf(sample['problems']) case final problems when problems.isNotEmpty)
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
