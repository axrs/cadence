/// Checks the imports of all workspace packages against the rules in `src/import_rules.dart`.
///
/// Give the workspace root as the first argument. The default is the current directory.
/// The exit code is 1 if a rule is broken, and 0 if all imports agree with the rules.
library;

import 'dart:io';

import 'src/import_rules.dart';

void main(List<String> args) {
  final violations = checkWorkspace(Directory(args.isEmpty ? '.' : args.first));
  for (final violation in violations) {
    stderr.writeln(violation);
  }
  if (violations.isEmpty) {
    stdout.writeln('All imports agree with the rules.');
  } else {
    stdout.writeln('Broken import rules: ${violations.length}.');
  }
  exitCode = violations.isEmpty ? 0 : 1;
}
