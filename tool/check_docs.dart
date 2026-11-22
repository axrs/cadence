/// Checks the documentation against the rules in `src/docs_rules.dart`.
///
/// Each relative link and each anchor resolves, each page is in an index, and each sample is equal to its region.
/// Each Dart block of the root `README.md`, and of the `README.md` and `example/README.md` of each package, must have a sample mark.
///
/// It also checks that each page of `src/reference_rules.dart` is equal to the code, and the API documentation of
/// each package with the rules in `src/api_docs_rules.dart`.
///
/// Give the root of the repository as the first argument. The default is the current directory. The check of the
/// API documentation runs `dart doc` for each package, and takes approximately one minute. To skip `dart doc`, give
/// `--no-dartdoc`.
///
/// The exit code is 1 if there is a problem, and 0 if the documentation agrees with the rules.
library;

import 'dart:io';

import 'src/api_docs_rules.dart';
import 'src/docs_rules.dart';
import 'src/reference_rules.dart';

Future<void> main(List<String> args) async {
  final paths = [
    for (final arg in args)
      if (!arg.startsWith('--')) arg,
  ];
  final root = Directory(paths.isEmpty ? '.' : paths.first);
  final packages = Directory('${root.path}/packages');
  final dartdoc = !args.contains('--no-dartdoc');
  final problems = [
    ...checkDocs(root).map((problem) => '$problem'),
    ...referenceProblems(root),
    ...lintProblems(File('${root.path}/analysis_options.yaml').readAsStringSync()),
    ...ignoreProblems(packages),
    if (dartdoc) ...await dartdocProblemsIn(packages),
  ];
  for (final problem in problems) {
    stderr.writeln(problem);
  }
  if (!dartdoc) stdout.writeln('The check did not run `dart doc` (--no-dartdoc).');
  if (problems.isEmpty) {
    stdout.writeln('The documentation agrees with the rules.');
  } else {
    stdout.writeln('Problems in the documentation: ${problems.length}.');
  }
  exitCode = problems.isEmpty ? 0 : 1;
}
