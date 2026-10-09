/// The `build_runner` builder that writes the contracts of annotated classes.
///
/// Add `cadence_contract_gen` and `build_runner` to `dev_dependencies`, add `part '<file>.g.dart';` to the file of
/// the annotated classes, and run `dart run build_runner build`.
library;

import 'package:build/build.dart';

import 'src/contract_generator.dart';

export 'src/contract_generator.dart' show GeneratedContracts, generateContracts;

/// Makes the builder that writes `<file>.g.dart` for each library with an annotated class.
Builder contractBuilder(BuilderOptions options) => const ContractBuilder();

/// Writes `<file>.g.dart`, the part file with the contracts of the annotated classes of `<file>.dart`.
final class ContractBuilder implements Builder {
  /// Makes the builder.
  const ContractBuilder();

  @override
  Map<String, List<String>> get buildExtensions => const {
    '.dart': ['.g.dart'],
  };

  @override
  Future<void> build(BuildStep buildStep) async {
    if (!await buildStep.resolver.isLibrary(buildStep.inputId)) return;
    final library = await buildStep.resolver.libraryFor(buildStep.inputId);
    final generated = generateContracts(library, partOf: buildStep.inputId.pathSegments.last);
    for (final error in generated.errors) {
      log.severe('${buildStep.inputId.path}: $error');
    }
    if (generated.source case final source?) {
      await buildStep.writeAsString(buildStep.inputId.changeExtension('.g.dart'), source);
    }
  }
}
