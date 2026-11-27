/// Checks the comments of the repository for some rules of ASD-STE100: see `src/ste_rules.dart`.
///
/// Give the root of the repository as the first argument. The default is the current directory. The report gives
/// the count of each rule and the first findings of each rule. With `--all`, the report gives each finding.
///
/// The check gives warnings only, so the exit code is 0. With `--strict`, the exit code is 1 if the check finds a
/// problem.
library;

import 'dart:io';

import 'src/ste_rules.dart';

void main(List<String> args) {
  final all = args.contains('--all');
  final strict = args.contains('--strict');
  final paths = args.where((arg) => !arg.startsWith('--')).toList();
  // The check above keeps the index in the range of the list.
  // ignore: avoid-unsafe-collection-methods
  final findings = steFindingsIn(Directory(paths.isEmpty ? '.' : paths.first));
  stdout.write(steReport(findings, first: all ? null : 10));
  if (findings.isEmpty) {
    stdout.writeln('The comments obey the rules of the STE check.');
  } else {
    stdout.writeln('The STE check found ${findings.length} warnings.');
  }
  exitCode = strict && findings.isNotEmpty ? 1 : 0;
}
