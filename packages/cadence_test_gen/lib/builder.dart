/// The `build_runner` builder that writes the test classes of the interfaces of `@Mk`.
///
/// Add `cadence_test_gen` and `build_runner` to `dev_dependencies`, add `part '<file>.mk.g.dart';` to the library
/// with `@Mk`, and run `dart run build_runner build`.
library;

import 'package:build/build.dart';

import 'src/mk_generator.dart';

export 'src/mk_generator.dart' show GeneratedMk, generateMk;

/// Makes the builder that writes `<file>.mk.g.dart` for each library with `@Mk`.
Builder mkBuilder(BuilderOptions options) => const MkBuilder();

/// Writes `<file>.mk.g.dart`, the part file with the test classes of the interfaces of `@Mk` on `<file>.dart`.
final class MkBuilder implements Builder {
  /// Makes the builder.
  const MkBuilder();

  @override
  Map<String, List<String>> get buildExtensions => const {
    '.dart': ['.mk.g.dart'],
  };

  @override
  Future<void> build(BuildStep buildStep) async {
    if (buildStep.inputId.path.endsWith('.g.dart')) return;
    if (!await buildStep.resolver.isLibrary(buildStep.inputId)) return;
    final library = await buildStep.resolver.libraryFor(buildStep.inputId);
    final generated = generateMk(library, partOf: buildStep.inputId.pathSegments.last);
    for (final error in generated.errors) {
      log.severe('${buildStep.inputId.path}: $error');
    }
    if (generated.source case final source?) {
      await buildStep.writeAsString(buildStep.inputId.changeExtension('.mk.g.dart'), source);
    }
  }
}
