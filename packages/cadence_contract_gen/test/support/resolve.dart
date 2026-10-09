// Resolves a library of the tests with the analyzer, so a test can run the generator without build_runner.
import 'package:analyzer/dart/analysis/analysis_context_collection.dart';
import 'package:analyzer/dart/analysis/results.dart';
import 'package:analyzer/dart/element/element.dart';
import 'package:path/path.dart' as p;

final _collection = AnalysisContextCollection(includedPaths: [p.absolute('test')]);

/// Gives the resolved element of the library at [path], relative to the package.
Future<LibraryElement> resolveLibrary(String path) async {
  final file = p.normalize(p.absolute(path));
  final result = await _collection.contextFor(file).currentSession.getResolvedLibrary(file);
  return (result as ResolvedLibraryResult).element;
}
