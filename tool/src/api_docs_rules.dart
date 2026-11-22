/// The rules of the API documentation of each package.
///
/// The lint `public_member_api_docs` stays active, and no file stops it. `dart doc` gives no warnings and no errors.
library;

import 'dart:io';

/// The lint that makes `dart analyze` fail for a public member with no doc comment.
const docsLint = 'public_member_api_docs';

final _lintLine = RegExp(r'^\s*-\s*public_member_api_docs\s*(#.*)?$', multiLine: true);
final _ignore = RegExp(r'//\s*ignore(?:_for_file)?:[^\n]*\bpublic_member_api_docs\b');
final _found = RegExp(r'Found (\d+) warnings? and (\d+) errors?\.');
final _report = RegExp(r'^\s*(warning|error): ');

/// Gives a problem if the text of `analysis_options.yaml` [options] does not make [docsLint] active.
List<String> lintProblems(String options) => [
  if (!_lintLine.hasMatch(options))
    'analysis_options.yaml: turn on the lint $docsLint. Without it, `dart analyze` does not find a public member '
        'with no doc comment.',
];

/// Gives a problem for each Dart file in the `lib` folder of a package in [packages] that stops [docsLint] with an
/// `ignore`.
///
/// The function does not go into a `.dart_tool` or a `build` folder. They have generated code and copied packages.
List<String> ignoreProblems(Directory packages) => [
  for (final entity in _sources(packages))
    if (entity.path.endsWith('.dart') && entity.path.replaceAll(r'\', '/').contains('/lib/'))
      for (final (index, line) in entity.readAsLinesSync().indexed)
        if (_ignore.hasMatch(line))
          '${_relative(entity.path, packages.parent.path)}:${index + 1}: do not turn off $docsLint. Give the member '
              'a doc comment.',
];

/// Gives the problems in the output of `dart doc --dry-run` for the [package].
///
/// The problems are the lines with `warning:` or `error:`, each with the next line, which tells where the problem
/// is. If the output has no summary line, or the [exitCode] is not 0, the output itself is a problem.
List<String> dartdocProblems(String package, String output, int exitCode) {
  final lines = output.split(RegExp(r'\r?\n'));
  final problems = <String>[
    for (final (index, line) in lines.indexed)
      if (_report.hasMatch(line))
        '$package: dart doc: ${line.trim()}'
            // The check above keeps the index in the range of the list.
            // ignore: avoid-unsafe-collection-methods
            '${index + 1 < lines.length && lines[index + 1].trim().startsWith('from ') ? ' (${lines[index + 1].trim()})' : ''}',
  ];
  final found = _found.allMatches(output).lastOrNull;
  if (problems.isEmpty && (found == null || exitCode != 0 || found[1] != '0' || found[2] != '0')) {
    problems.add('$package: dart doc did not pass (exit code $exitCode): ${output.trim()}');
  }
  return problems;
}

/// Runs `dart doc --dry-run` for each package in [packages], [parallel] at a time, and gives the problems.
Future<List<String>> dartdocProblemsIn(Directory packages, {int parallel = 4}) async {
  final folders = [
    for (final entity in packages.listSync()..sort((a, b) => a.path.compareTo(b.path)))
      if (entity is Directory && File('${entity.path}/pubspec.yaml').existsSync()) entity,
  ];
  final results = List<List<String>>.filled(folders.length, const []);
  // A dry run makes an empty output folder. Put it in a temporary folder, not in the package.
  final output = await Directory.systemTemp.createTemp('dartdoc_');
  var next = 0;
  Future<void> worker() async {
    while (next < folders.length) {
      final index = next++;
      // The check above keeps the index in the range of the list.
      // ignore: avoid-unsafe-collection-methods
      final folder = folders[index];
      final out = '${output.path}/$index';
      final run = await Process.run(Platform.resolvedExecutable, ['doc', '--dry-run', '--output', out, folder.path]);
      final name = folder.uri.pathSegments.where((segment) => segment.isNotEmpty).last;
      results[index] = dartdocProblems(name, '${run.stdout}\n${run.stderr}', run.exitCode);
    }
  }

  await Future.wait([for (var i = 0; i < parallel; i++) worker()]);
  await output.delete(recursive: true);
  return [for (final problems in results) ...problems];
}

String _relative(String path, String root) {
  final normal = path.replaceAll(r'\', '/');
  final base = root.replaceAll(r'\', '/');
  return normal.startsWith('$base/') ? normal.substring(base.length + 1) : normal;
}

/// Gives each file in the [folder] and its folders, but not in a `.dart_tool` or a `build` folder.
Iterable<File> _sources(Directory folder) sync* {
  for (final entity in folder.listSync()) {
    final name = entity.uri.pathSegments.where((part) => part.isNotEmpty).lastOrNull;
    if (entity is File) {
      yield entity;
    } else if (entity is Directory && name != '.dart_tool' && name != 'build') {
      yield* _sources(entity);
    }
  }
}
