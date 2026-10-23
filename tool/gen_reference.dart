/// Writes the pages of `documentation/reference` that the code makes: see `src/reference_rules.dart`.
///
/// Give the root of the repository as the first argument. The default is the current directory. With `--check`,
/// the tool writes nothing. The exit code is then 1 if a page is not equal to the code.
library;

import 'dart:io';

import 'src/reference_rules.dart';

void main(List<String> args) {
  final check = args.contains('--check');
  final paths = args.where((arg) => arg != '--check').toList();
  final root = Directory(paths.isEmpty ? '.' : paths.first);
  if (check) {
    final problems = referenceProblems(root);
    problems.forEach(stderr.writeln);
    exitCode = problems.isEmpty ? 0 : 1;
    return;
  }
  final rows = issueKindsIn(root);
  File('${root.path}/$issuesPagePath').writeAsStringSync(issuesPage(rows));
  stdout.writeln('Wrote $issuesPagePath: ${rows.length} issue kinds.');
}
