/// The builder of the typed client results of the endpoints of another package.
library;

import 'package:build/build.dart';

import 'client_responses.dart';

/// The endpoint libraries of the option `endpoints`, and each problem in the option.
typedef EndpointLibraries = ({List<Uri> libraries, List<String> errors});

/// Reads the option `endpoints`: a list of `package:` URIs of Dart libraries, each with its own output path.
///
/// The output of `package:shop_contracts/products/get_product.dart` is `lib/products/get_product.responses.g.dart`.
/// This function collects each problem, and does not throw.
EndpointLibraries readEndpointLibraries(Object? option) {
  if (option is! List) return (libraries: const [], errors: const ['endpoints: give a list of package: URIs.']);
  final errors = <String>[];
  final libraries = <Uri>[];
  final outputs = <String>{};
  for (final entry in option) {
    final uri = entry is String ? Uri.tryParse(entry) : null;
    if (uri == null || !uri.isScheme('package') || !uri.path.endsWith('.dart') || uri.pathSegments.length < 2) {
      errors.add('endpoints: "$entry" is not a package: URI of a Dart library.');
    } else if (!outputs.add(responsesPathOf(uri))) {
      errors.add('endpoints: "$entry" gives the same output as another library.');
    } else {
      libraries.add(uri);
    }
  }
  return (libraries: libraries, errors: errors);
}

/// Gives the path of the output of the endpoint [library], in the folder `lib` of the package that builds.
///
/// The path keeps the folders of the library in its package: `package:a/b/c.dart` gives `lib/b/c.responses.g.dart`.
String responsesPathOf(Uri library) {
  final path = library.pathSegments.skip(1).join('/');
  return 'lib/${path.substring(0, path.length - '.dart'.length)}.responses.g.dart';
}

/// Writes the typed client results of the endpoint libraries of another package, in the package that builds.
///
/// The client package turns it on with the option `endpoints`. The contracts package then needs only
/// `cadence_contract`, and the client package needs `cadence_treble` (D151).
final class PackageResponsesBuilder implements Builder {
  /// Makes the builder for the endpoint [libraries]. The builder logs each of the [errors], and writes nothing.
  const PackageResponsesBuilder(this.libraries, {this.errors = const []});

  /// The endpoint libraries, each a `package:` URI.
  final List<Uri> libraries;

  /// The problems in the option `endpoints`.
  final List<String> errors;

  @override
  Map<String, List<String>> get buildExtensions => {
    r'$package$': [for (final library in libraries) responsesPathOf(library)],
  };

  @override
  Future<void> build(BuildStep buildStep) async {
    errors.forEach(log.severe);
    for (final library in libraries) {
      await _write(buildStep, library);
    }
  }

  /// Writes the output of the endpoint [library]. If the library has a problem, logs it, and writes nothing.
  Future<void> _write(BuildStep buildStep, Uri library) async {
    final input = AssetId.resolve(library);
    if (!await buildStep.resolver.isLibrary(input)) {
      log.severe('endpoints: $library is not a library that this package can read. Add its package as a dependency.');
      return;
    }
    final generated = generateClientResponses(await buildStep.resolver.libraryFor(input), source: '$library');
    for (final error in generated.errors) {
      log.severe('$library: $error');
    }
    if (generated.source case final source?) {
      await buildStep.writeAsString(AssetId(buildStep.inputId.package, responsesPathOf(library)), source);
    }
  }
}
