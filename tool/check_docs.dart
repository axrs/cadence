/// Checks the documentation against the rules in `src/docs_rules.dart`: each relative link and each anchor
/// resolves, and each page is in an index. It also checks that each page of `src/reference_rules.dart` is equal to
/// the code.
///
/// Give the root of the repository as the first argument. The default is the current directory.
/// The exit code is 1 if there is a problem, and 0 if the documentation agrees with the rules.
library;

import 'dart:io';

import 'src/docs_rules.dart';
import 'src/reference_rules.dart';

void main(List<String> args) {
  final root = Directory(args.isEmpty ? '.' : args.first);
  final problems = [...checkDocs(root).map((problem) => '$problem'), ...referenceProblems(root)];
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
