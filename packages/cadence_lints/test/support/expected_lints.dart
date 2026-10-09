// Reads the fixtures of the tests, and runs a rule on them.
import 'dart:io';

import 'package:analyzer/dart/analysis/analysis_context_collection.dart';
import 'package:analyzer/dart/analysis/results.dart';
import 'package:analyzer/dart/ast/syntactic_entity.dart';
import 'package:path/path.dart' as p;

final _collection = AnalysisContextCollection(includedPaths: [p.absolute('test')]);

/// Gives the resolved unit of the file at [path], relative to the package.
Future<ResolvedUnitResult> resolveUnit(String path) async {
  final file = p.normalize(p.absolute(path));
  final result = await _collection.contextFor(file).currentSession.getResolvedUnit(file);
  return result as ResolvedUnitResult;
}

/// Gives the number of each line after a comment `// expect_lint: <rule>` in [path], from 1.
List<int> expectedLines(String path, String rule) {
  final lines = File(path).readAsLinesSync();
  return [
    for (var index = 0; index < lines.length; index++)
      if (lines[index].trim() == '// expect_lint: $rule') index + 2,
  ];
}

/// Gives the number of the line of each node or token in [found], from 1.
List<int> foundLines(ResolvedUnitResult unit, Iterable<SyntacticEntity> found) => [
  for (final item in found) unit.lineInfo.getLocation(item.offset).lineNumber,
];

/// Gives the resolved unit of each Dart file in the folder [path], relative to the package.
Future<List<ResolvedUnitResult>> resolveFolder(String path) async {
  final folder = p.normalize(p.absolute(path));
  final context = AnalysisContextCollection(includedPaths: [folder]).contextFor(folder);
  return [
    for (final file in context.contextRoot.analyzedFiles().where((file) => file.endsWith('.dart')))
      await context.currentSession.getResolvedUnit(file) as ResolvedUnitResult,
  ];
}

/// Gives the resolved unit of the file at [path], with a context for the file only.
Future<ResolvedUnitResult> resolveFile(String path) async {
  final file = p.normalize(p.absolute(path));
  final context = AnalysisContextCollection(includedPaths: [file]).contextFor(file);
  return await context.currentSession.getResolvedUnit(file) as ResolvedUnitResult;
}
