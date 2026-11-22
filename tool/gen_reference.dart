/// Writes the pages of `documentation/reference` that the code makes: see `src/reference_rules.dart`.
///
/// Give the root of the repository as the first argument. The default is the current directory. With `--check`,
/// the tool writes nothing. The exit code is then 1 if a page is not equal to the code.
///
/// If an option of the usage of `cadence` has no text, the tool writes no page of the commands, and the exit code is 1.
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
  final kinds = issueKindsIn(root);
  File('${root.path}/$issuesPagePath').writeAsStringSync(issuesPage(kinds));
  stdout.writeln('Wrote $issuesPagePath: ${kinds.length} issue kinds.');
  final nodes = nodesIn(root);
  File('${root.path}/$nodesPagePath').writeAsStringSync(nodesPage(nodes));
  stdout.writeln('Wrote $nodesPagePath: ${nodes.length} nodes.');
  final commands = commandsIn(root);
  if (usageProblems(commands) case final problems when problems.isNotEmpty) {
    problems.forEach(stderr.writeln);
    exitCode = 1;
    return;
  }
  File('${root.path}/$cliPagePath').writeAsStringSync(cliPage(commands));
  stdout.writeln('Wrote $cliPagePath: ${commands.length} commands.');
  File('${root.path}/$runtimePagePath').writeAsStringSync(runtimePage(policiesIn(root), metricsIn(root)));
  stdout.writeln('Wrote $runtimePagePath.');
  final lints = lintsIn(root);
  File('${root.path}/$lintsPagePath').writeAsStringSync(lintsPage(lints));
  stdout.writeln('Wrote $lintsPagePath: ${lints.length} rules.');
  final packages = packagesIn(root);
  File('${root.path}/$packagesPagePath').writeAsStringSync(packagesPage(packages));
  stdout.writeln('Wrote $packagesPagePath: ${packages.length} packages.');
}
