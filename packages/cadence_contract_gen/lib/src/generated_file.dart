/// The parts that each builder of this package shares: the build step and the format of a written file.
library;

import 'package:analyzer/dart/element/element.dart';
import 'package:build/build.dart';
import 'package:dart_style/dart_style.dart';

/// The first line of each file that a generator writes.
const generatedHeader = '// GENERATED CODE. Do not change this file. Run build_runner to write it again.';

/// The source that a generator wrote for one library, and each problem that it found.
///
/// If the list `errors` is not empty, `source` is `null`.
typedef GeneratedSource = ({String? source, List<String> errors});

/// Writes the source for [library]. The input file of the library has the name [file], for example `endpoints.dart`.
typedef GenerateSource = GeneratedSource Function(LibraryElement library, String file);

/// Formats [source], the text of a generated file for [library].
///
/// If the text does not parse, gives the error as the result `error`, and does not throw.
({String? text, String? error}) formatGenerated(String source, LibraryElement library) {
  final formatter = DartFormatter(
    languageVersion: library.languageVersion.effective,
    pageWidth: 120,
    trailingCommas: .preserve,
  );
  try {
    return (text: formatter.format(source), error: null);
  } on FormatterException catch (error) {
    // The generators escape each text of the user. If the source still does not parse, give the error.
    return (text: null, error: 'The generated source does not parse: ${error.message()}');
  }
}

/// Writes the output of [generate] for the input of [buildStep] to the file with the extension [extension].
///
/// The step skips an input that a builder wrote (`.g.dart`) and an input that is not a library. It logs each error.
Future<void> writeGenerated(BuildStep buildStep, String extension, GenerateSource generate) async {
  final input = buildStep.inputId;
  if (input.path.endsWith('.g.dart')) return;
  if (!await buildStep.resolver.isLibrary(input)) return;
  final library = await buildStep.resolver.libraryFor(input);
  // The path of an asset always has one segment or more.
  // ignore: avoid-unsafe-collection-methods
  final generated = generate(library, input.pathSegments.last);
  for (final error in generated.errors) {
    log.severe('${input.path}: $error');
  }
  if (generated.source case final source?) {
    await buildStep.writeAsString(input.changeExtension(extension), source);
  }
}
