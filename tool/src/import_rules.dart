/// The imports that the workspace packages must not use, and a checker for them.
library;

import 'dart:io';

/// The imports that each package must not use. They come from the dependency rules in the architecture document.
///
/// An entry is the start of an import URI. For example, `package:shelf` also stops `package:shelf_router`.
/// The pubspec of each package controls the other dependencies.
const forbiddenImports = {
  'cadence_contract': [
    'dart:io',
    'dart:html',
    'package:shelf',
    'package:dart_frog',
    'package:flutter/',
    'package:cadence',
  ],
  'cadence': ['dart:io', 'package:shelf', 'package:dart_frog', 'package:aws'],
  'cadence_io': ['package:shelf', 'package:dart_frog'],
  'cadence_lambda': ['package:shelf'],
  'cadence_relic': ['package:shelf', 'package:dart_frog'],
  'cadence_server': ['package:shelf', 'package:dart_frog'],
  'cadence_sqlite': ['package:shelf', 'package:dart_frog', 'package:postgres', 'package:cadence_sql/'],
};

/// A broken import rule.
final class Violation {
  /// Makes a violation at [line] in [file].
  const Violation(this.file, this.line, this.message);

  /// The path of the file, from the workspace root.
  final String file;

  /// The line of the import or export directive. The first line is 1.
  final int line;

  /// A description of the problem.
  final String message;

  @override
  String toString() => '$file:$line: $message';
}

/// Returns the imports that [package] must not use.
///
/// Only the bridge packages `cadence_treble` and `cadence_treble_test` can import `treble`, and only `cadence_slang`
/// can import `slang`. A `<app>_contracts` package must not import `<app>_service`.
List<String> forbiddenFor(String package) => [
  ...?forbiddenImports[package],
  if (package.startsWith('cadence') && !_bridges.contains(package)) 'package:treble/',
  if (package.startsWith('cadence') && package != 'cadence_slang') 'package:slang/',
  if (package.endsWith('_contracts')) 'package:${package.substring(0, package.length - '_contracts'.length)}_service/',
];

/// The packages that can import `treble`.
const _bridges = {'cadence_treble', 'cadence_treble_test'};

final _directive = RegExp(r'^(import|export)\b');
final _quoted = RegExp('''['"]([^'"]+)['"]''');

/// Checks the import and export directives in [source], a file of [package]. Puts [file] in each [Violation].
List<Violation> checkFile(String package, String file, String source) {
  final forbidden = forbiddenFor(package);
  final lines = source.split('\n');
  final violations = <Violation>[];
  for (var i = 0; i < lines.length; i++) {
    if (!_directive.hasMatch(lines[i])) continue;
    final start = i;
    // A directive can continue on the next lines, for example a conditional import. It stops at `;`.
    final directive = StringBuffer(lines[i]);
    while (!lines[i].contains(';') && i + 1 < lines.length) {
      // The check above keeps the index in the range of the list.
      // ignore: avoid-unsafe-collection-methods
      directive.writeln(lines[++i]);
    }
    for (final match in _quoted.allMatches(directive.toString())) {
      final uri = match.group(1)!;
      if (uri.startsWith('package:$package/')) continue;
      for (final prefix in forbidden.where(uri.startsWith)) {
        violations.add(Violation(file, start + 1, '$package must not import $uri (rule: $prefix)'));
      }
    }
  }
  return violations;
}

/// Checks the Dart files in `lib/` and `bin/` of each package in `packages/` and `examples/` below [root].
List<Violation> checkWorkspace(Directory root) {
  final rootPath = root.absolute.path.replaceAll(r'\', '/');
  final pubspecs = [
    for (final top in ['packages', 'examples'])
      if (Directory('${root.path}/$top').existsSync())
        ...Directory('${root.path}/$top')
            .listSync(recursive: true)
            .whereType<File>()
            .where((f) => f.uri.pathSegments.last == 'pubspec.yaml' && !f.path.contains('.dart_tool')),
  ];
  final violations = <Violation>[];
  for (final pubspec in pubspecs) {
    final package = RegExp(r'^name:\s*(\S+)', multiLine: true).firstMatch(pubspec.readAsStringSync())?.group(1);
    if (package == null) continue;
    for (final top in ['lib', 'bin']) {
      final dir = Directory('${pubspec.parent.path}/$top');
      if (!dir.existsSync()) continue;
      for (final file in dir.listSync(recursive: true).whereType<File>().where((f) => f.path.endsWith('.dart'))) {
        final path = file.absolute.path.replaceAll(r'\', '/').substring(rootPath.length + 1);
        violations.addAll(checkFile(package, path, file.readAsStringSync()));
      }
    }
  }
  return violations..sort((a, b) => '${a.file}:${a.line}'.compareTo('${b.file}:${b.line}'));
}
