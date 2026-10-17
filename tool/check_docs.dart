/// Checks the documentation against the rules in `src/docs_rules.dart`: each relative link and each anchor
/// resolves, and each page is in an index.
///
/// Give the root of the repository as the first argument. The default is the current directory.
/// The exit code is 1 if there is a problem, and 0 if the documentation agrees with the rules.
library;

import 'dart:io';

import 'src/docs_rules.dart';

void main(List<String> args) {
  final problems = checkDocs(Directory(args.isEmpty ? '.' : args.first));
  for (final problem in problems) {
    stderr.writeln(problem);
  }
  if (problems.isEmpty) {
    stdout.writeln('The documentation agrees with the rules.');
  } else {
    stdout.writeln('Problems in the documentation: ${problems.length}.');
  }
  exitCode = problems.isEmpty ? 0 : 1;
}
