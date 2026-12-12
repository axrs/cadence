/// Runs the showcase scenarios through a compiled bootstrap and `FakeRuntimeApiServer`.
///
/// The environment variable `CADENCE_BOOTSTRAP` selects the target:
///
/// - `host`: compile the bootstrap for this host, and run the binary directly.
/// - `linux-arm64`: compile the bootstrap for Linux on arm64, and run the binary in a `debian:bookworm-slim`
///   container. This target needs Docker.
///
/// Without the variable, the test is skipped. For example:
///
/// ```sh
/// CADENCE_BOOTSTRAP=host dart test test/scenarios_compiled_bootstrap_test.dart
/// ```
library;

import 'dart:io';

import 'package:cadence_lambda_test/cadence_lambda_test.dart';
import 'package:test/test.dart';

import 'support/scenario_runner.dart';

void main() {
  final target = Platform.environment['CADENCE_BOOTSTRAP'];
  if (target == null) {
    test('the compiled bootstrap', () {}, skip: 'Set CADENCE_BOOTSTRAP to host or linux-arm64.');
    return;
  }
  runShowcaseScenarios(
    'the compiled bootstrap ($target)',
    () => CompiledBootstrapAdapter(
      target,
      bootstrap: 'test/bootstrap/showcase_bootstrap.dart',
      listHeaders: const {'vary'},
    ),
  );
}
