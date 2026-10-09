/// The rules of `cadence_lints` in `cadence check`.
library;

import 'dart:convert';
import 'dart:io';

import 'package:analyzer/dart/analysis/analysis_context_collection.dart';
import 'package:analyzer/dart/analysis/results.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/syntactic_entity.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_lints/cadence_lints.dart';
import 'package:path/path.dart' as p;
import 'package:yaml/yaml.dart';

/// One problem that a rule of `cadence_lints` found.
final class LintFinding {
  /// Makes the finding of the [rule] at the [line] and the [column] of the file [path].
  const LintFinding({
    required this.path,
    required this.line,
    required this.column,
    required this.rule,
    required this.message,
  });

  /// The absolute path of the file.
  final String path;

  /// The line of the problem, from 1.
  final int line;

  /// The column of the problem, from 1.
  final int column;

  /// The name of the rule, for example `avoid_throw_in_handler`.
  final String rule;

  /// The message of the rule.
  final String message;

  @override
  String toString() => '$path:$line:$column $rule: $message';
}

/// Runs the rules of `cadence_lints` on the Dart files in [folders], and gives each finding.
typedef LintRunner = Future<Checked<List<LintFinding>>> Function(List<String> folders);

typedef _Rule = (String name, String message, List<SyntacticEntity> Function(CompilationUnit unit));

final List<_Rule> _rules = [
  (AvoidThrowInHandler.code.lowerCaseName, AvoidThrowInHandler.code.problemMessage, AvoidThrowInHandler.find),
  (
    AvoidNullAssertionInHandler.code.lowerCaseName,
    AvoidNullAssertionInHandler.code.problemMessage,
    AvoidNullAssertionInHandler.find,
  ),
  (PreferCheckedStore.code.lowerCaseName, PreferCheckedStore.code.problemMessage, PreferCheckedStore.find),
  (RulesMustBeConst.code.lowerCaseName, RulesMustBeConst.code.problemMessage, RulesMustBeConst.find),
  (
    UnsafeMethodsDeclareIdempotency.code.lowerCaseName,
    UnsafeMethodsDeclareIdempotency.code.problemMessage,
    UnsafeMethodsDeclareIdempotency.find,
  ),
];

/// The names of the rules that [runLints] runs, in their sequence.
List<String> get lintRules => [for (final (name, _, _) in _rules) name];

/// Resolves each Dart file in [folders] with the analyzer, and runs each rule of `cadence_lints` on it.
///
/// A folder that does not exist has no files. The findings are in the sequence of the files and of the rules. If the
/// analyzer fails, the result is a `Fail` with `Unexpected`. This function does not throw.
Future<Checked<List<LintFinding>>> runLints(List<String> folders) => Checked.guardAsync(() async {
  final existing = [
    for (final folder in folders)
      if (Directory(folder).existsSync()) p.normalize(p.absolute(folder)),
  ];
  if (existing.isEmpty) return const <LintFinding>[];
  final collection = AnalysisContextCollection(includedPaths: existing);
  final findings = <LintFinding>[];
  for (final context in collection.contexts) {
    final files = context.contextRoot.analyzedFiles().where((file) => file.endsWith('.dart')).toList()..sort();
    for (final file in files) {
      final result = await context.currentSession.getResolvedUnit(file);
      if (result is! ResolvedUnitResult) continue;
      for (final (name, message, find) in _rules) {
        for (final entity in find(result.unit)) {
          final location = result.lineInfo.getLocation(entity.offset);
          findings.add(
            LintFinding(
              path: file,
              line: location.lineNumber,
              column: location.columnNumber,
              rule: name,
              message: message,
            ),
          );
        }
      }
    }
  }
  return findings;
});

/// Gives the folders of the code of the app of the service in [service]: the code that `cadence check` lints.
///
/// The folders are the `lib` folder of the service, and the `lib` folder of each local package in the
/// `dependencies` of the service. A local package is in the folder of the `.dart_tool/package_config.json` of the
/// service or of its workspace, not in the cache of pub. The function does not give a package of cadence (a name
/// `cadence` or `cadence_…`), because it is not code of the app. If it cannot read a file, it gives only the
/// `lib` folder of the service. This function does not throw.
List<String> lintFolders(Directory service) {
  final own = p.join(p.absolute(service.path), 'lib');
  try {
    final pubspec = loadYaml(File(p.join(service.path, 'pubspec.yaml')).readAsStringSync());
    final dependencies = pubspec is YamlMap ? pubspec['dependencies'] : null;
    final config = _packageConfig(Directory(p.absolute(service.path)));
    if (dependencies is! YamlMap || config == null) return [own];
    final json = jsonDecode(config.readAsStringSync());
    final packages = json is Map<String, Object?> ? json['packages'] : null;
    if (packages is! List<Object?>) return [own];
    final workspace = config.parent.parent.path;
    return [
      own,
      for (final package in packages.whereType<Map<String, Object?>>())
        if (package['name'] case final String name
            when dependencies.containsKey(name) && name != 'cadence' && !name.startsWith('cadence_'))
          if (package['rootUri'] case final String rootUri)
            if (p.fromUri(config.uri.resolve(rootUri.endsWith('/') ? rootUri : '$rootUri/')) case final root
                when p.isWithin(workspace, root))
              p.join(p.normalize(root), 'lib'),
    ];
  } on Object {
    return [own];
  }
}

/// Finds `.dart_tool/package_config.json` in [directory] or in a folder above it, or gives `null`.
File? _packageConfig(Directory directory) {
  for (
    Directory? folder = directory;
    folder != null;
    folder = folder.parent.path == folder.path ? null : folder.parent
  ) {
    final file = File(p.join(folder.path, '.dart_tool', 'package_config.json'));
    if (file.existsSync()) return file;
  }
  return null;
}
