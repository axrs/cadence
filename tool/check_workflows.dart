/// Checks that each GitHub workflow only calls `task`, with tasks that `Taskfile.yml` has.
///
/// Give the workspace root as the first argument. The default is the current directory.
/// The exit code is 1 if a workflow breaks the rule, and 0 if each workflow agrees with it.
library;

import 'dart:io';

import 'src/workflow_rules.dart';

void main(List<String> args) {
  final problems = checkWorkflows(Directory(args.firstOrNull ?? '.'));
  for (final problem in problems) {
    stderr.writeln(problem);
  }
  if (problems.isEmpty) {
    stdout.writeln('Each GitHub workflow only calls task.');
  } else {
    stdout.writeln('Broken workflow rules: ${problems.length}.');
  }
  exitCode = problems.isEmpty ? 0 : 1;
}
