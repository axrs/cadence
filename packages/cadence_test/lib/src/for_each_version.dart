/// One test for each version of an endpoint and each version source.
library;

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:test_api/scaffolding.dart' show test;

import 'mk_request.dart';

/// Adds the version to a request, as one version source does.
typedef Versioned = MkRequest Function(MkRequest request);

/// Adds a test with the [body] for each version that the [endpoint] serves, and for each source in [via].
///
/// The versions are the known versions of [versions] that `Endpoint.versions` contains. A version that is retired
/// at the time of the system is not there, because a request for it gets `410`. The default [via] is the sources
/// of [versions].
///
/// The [body] gets the version and a [Versioned] function. The function adds the version to a request, in the
/// place that the source reads:
///
/// ```dart
/// forEachVersion(getProduct, versions: shopVersions, (v, versioned) async {
///   final res = await app.send(versioned(MkRequest.get('/products/prd_1')));
///   expect(res, allOf(hasStatus(200), hasHeader('api-version', ['$v'])));
/// });
/// ```
///
/// If [versions] has no source, there is one test for each version, and the function gives the request with no
/// change.
void forEachVersion(
  Endpoint<Object?> endpoint,
  Future<void> Function(ApiVersion version, Versioned versioned) body, {
  required VersionPolicy versions,
  List<VersionSource>? via,
}) {
  final now = DateTime.now().toUtc();
  final sources = via ?? versions.sources;
  for (final version in versions.known) {
    if (!endpoint.versions.contains(version)) continue;
    if (versions.infoOf(version)?.retiredAt(now) ?? false) continue;
    if (sources.isEmpty) {
      test('${endpoint.name} in version $version', () => body(version, (request) => request));
      continue;
    }
    for (final source in sources) {
      test(
        '${endpoint.name} in version $version, from the $source',
        () => body(version, (request) => request.version(version, via: source)),
      );
    }
  }
}
