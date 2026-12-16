/// The `build_runner` builder that writes the contracts of annotated classes.
///
/// Add `cadence_contract_gen` and `build_runner` to `dev_dependencies`, add `part '<file>.g.dart';` to the file of
/// the annotated classes, and run `dart run build_runner build`.
library;

import 'package:build/build.dart';

import 'src/client_responses.dart';
import 'src/contract_generator.dart';
import 'src/generated_file.dart';
import 'src/package_responses.dart';

export 'src/client_responses.dart' show GeneratedResponses, generateClientResponses;
export 'src/contract_generator.dart' show GeneratedContracts, generateContracts;
export 'src/package_responses.dart'
    show EndpointLibraries, PackageResponsesBuilder, readEndpointLibraries, responsesPathOf;

/// Makes the builder that writes `<file>.g.dart` for each library with an annotated class.
Builder contractBuilder(BuilderOptions _) => const ContractBuilder();

/// Writes `<file>.g.dart`, the part file with the contracts of the annotated classes of `<file>.dart`.
final class ContractBuilder implements Builder {
  /// Makes the builder.
  const ContractBuilder();

  @override
  Map<String, List<String>> get buildExtensions => const {
    '.dart': ['.g.dart'],
  };

  @override
  Future<void> build(BuildStep buildStep) => writeGenerated(buildStep, '.g.dart', (library, file) {
    final generated = generateContracts(library, partOf: file);
    return (source: generated.source, errors: generated.errors);
  });
}

/// Makes the builder of the typed client results.
///
/// With the option `endpoints`, the builder writes the results of the endpoint libraries of another package, in the
/// package that builds (see [PackageResponsesBuilder]). With no option, it writes `<file>.responses.g.dart` for each
/// library of the package with a `const` endpoint (see [ClientResponsesBuilder]).
Builder clientResponsesBuilder(BuilderOptions options) => switch (options.config['endpoints']) {
  null => const ClientResponsesBuilder(),
  final Object option => _packageBuilder(readEndpointLibraries(option)),
};

Builder _packageBuilder(EndpointLibraries endpoints) =>
    PackageResponsesBuilder(endpoints.libraries, errors: endpoints.errors);

/// Writes `<file>.responses.g.dart`, the typed client results of the `const` endpoints of `<file>.dart`.
///
/// The builder does not apply automatically. A package that declares its own endpoints and makes the calls turns it
/// on in its `build.yaml`:
///
/// ```yaml
/// targets:
///   $default:
///     builders:
///       cadence_contract_gen:client_responses:
///         enabled: true
/// ```
///
/// The written library imports `cadence_treble`. Thus the package needs `cadence_treble` as a dependency. Do not turn
/// it on in a contracts package that a server shares: give the client package the option `endpoints` (D151).
final class ClientResponsesBuilder implements Builder {
  /// Makes the builder.
  const ClientResponsesBuilder();

  @override
  Map<String, List<String>> get buildExtensions => const {
    '.dart': ['.responses.g.dart'],
  };

  @override
  Future<void> build(BuildStep buildStep) => writeGenerated(buildStep, '.responses.g.dart', (library, file) {
    final generated = generateClientResponses(library, source: file);
    return (source: generated.source, errors: generated.errors);
  });
}
