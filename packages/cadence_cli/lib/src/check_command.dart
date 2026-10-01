/// The command `cadence check`.
library;

import 'dart:io';

import 'package:cadence_contract/cadence_contract.dart';

import 'app_runner.dart';
import 'cadence_config.dart';
import 'exit_codes.dart';

/// Runs `cadence check` for the [config] of the service in [directory], and gives the exit code.
///
/// The check builds the app with the tooling root, and then compares the contract snapshots with their files. It
/// writes every issue of the build and every changed snapshot to [out]. The check does not change a snapshot.
///
/// The exit code is:
///
/// - [exitOk] if the app builds and each snapshot is current.
/// - [exitProblem] if the build has issues, a snapshot is missing or changed, or the runner gives no result.
/// - [exitConfig] if a function of the configuration does not agree with its contract.
///
/// This method does not throw.
Future<int> check(
  CadenceConfig config, {
  required Directory directory,
  required AppRunner runner,
  required StringSink out,
  required StringSink err,
}) async {
  final Map<String, Object?> result;
  switch (await runner.run('check', checkRunnerSource(config), directory)) {
    case Fail(:final issues):
      err.writeln('cadence check could not build the app.');
      for (final issue in issues) {
        if (issue.hint case Because(:final reason)) err.writeln(reason);
      }
      return exitProblem;
    case Pass(:final value):
      result = value;
  }
  if (result['error'] case final String error) {
    err
      ..writeln('cadence check could not build the app with ${config.app} and ${config.tooling}.')
      ..writeln(error);
    return exitConfig;
  }

  final issues = _list(result['issues']);
  final warnings = _list(result['warnings']);
  final snapshots = _list(result['snapshots']);
  if (issues.isNotEmpty) {
    out.writeln('App.build found ${issues.length} issue(s):');
    for (final issue in issues) {
      out.writeln(_issueLine(issue));
    }
    out.writeln('The app does not build, so the check did not compare the contract snapshots.');
  } else {
    out.writeln('App.build: the app builds.');
  }
  if (warnings.isNotEmpty) {
    out.writeln('App.build gave ${warnings.length} warning(s):');
    for (final warning in warnings) {
      out.writeln(_issueLine(warning));
    }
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

  if (issues.isEmpty && stale == 0) {
    out.writeln('cadence check: no issues.');
    return exitOk;
  }
  out.writeln('cadence check: ${issues.length} build issue(s), $stale snapshot(s) not current.');
  return exitProblem;
}

String _issueLine(Map<String, Object?> issue) => [
  '  - ${issue['code']}',
  if (issue['pointer'] case final String pointer when pointer.isNotEmpty) ' at $pointer',
  if (issue['reason'] case final String reason) ': $reason',
].join();

List<Map<String, Object?>> _list(Object? value) => [
  if (value is List<Object?>)
    for (final item in value)
      if (item is Map<String, Object?>) item,
];

List<String> _texts(Object? value) => [
  if (value is List<Object?>)
    for (final item in value) '$item',
];
