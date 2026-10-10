/// The `build_runner` builder that writes the contracts of annotated classes.
///
/// Add `cadence_contract_gen` and `build_runner` to `dev_dependencies`, add `part '<file>.g.dart';` to the file of
/// the annotated classes, and run `dart run build_runner build`.
library;

import 'package:build/build.dart';

import 'src/client_responses.dart';
import 'src/contract_generator.dart';

export 'src/client_responses.dart' show GeneratedResponses, generateClientResponses;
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

/// Makes the builder that writes `<file>.responses.g.dart` for each library with a `const` endpoint.
Builder clientResponsesBuilder(BuilderOptions options) => const ClientResponsesBuilder();

/// Writes `<file>.responses.g.dart`, the typed client results of the `const` endpoints of `<file>.dart`.
///
/// The builder does not apply automatically. Turn it on in the `build.yaml` of the package of the contracts:
///
/// ```yaml
/// targets:
///   $default:
///     builders:
///       cadence_contract_gen:client_responses:
///         enabled: true
/// ```
///
/// The written library imports `cadence_treble`. Thus the package needs `cadence_treble` as a dependency.
final class ClientResponsesBuilder implements Builder {
  /// Makes the builder.
  const ClientResponsesBuilder();

  @override
  Map<String, List<String>> get buildExtensions => const {
    '.dart': ['.responses.g.dart'],
  };

  @override
  Future<void> build(BuildStep buildStep) async {
    if (buildStep.inputId.path.endsWith('.g.dart')) return;
    if (!await buildStep.resolver.isLibrary(buildStep.inputId)) return;
    final library = await buildStep.resolver.libraryFor(buildStep.inputId);
    final generated = generateClientResponses(library, source: buildStep.inputId.pathSegments.last);
    for (final error in generated.errors) {
      log.severe('${buildStep.inputId.path}: $error');
    }
    if (generated.source case final source?) {
      await buildStep.writeAsString(buildStep.inputId.changeExtension('.responses.g.dart'), source);
    }
  }
}
