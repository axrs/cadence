/// Runs the conformance suite through a compiled bootstrap and `FakeRuntimeApiServer`.
///
/// The check is slow, so it runs only if you set `CADENCE_BOOTSTRAP`:
///
/// - `host`: compile the bootstrap for this host, and run the binary directly.
/// - `linux-arm64`: compile the bootstrap for Linux on arm64, and run the binary in a `debian:bookworm-slim`
///   container for `linux/arm64`. On an x64 host, Docker emulates arm64 with QEMU.
///
/// Run it in `packages/cadence_test`:
///
/// ```sh
/// CADENCE_BOOTSTRAP=linux-arm64 dart test test/compiled_bootstrap_test.dart
/// ```
@Timeout(Duration(minutes: 5))
library;

import 'dart:io';

import 'package:cadence_lambda_test/cadence_lambda_test.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:test/test.dart';

void main() {
  final target = Platform.environment['CADENCE_BOOTSTRAP'];
  if (target == null) {
    test('the compiled bootstrap', () {}, skip: 'Set CADENCE_BOOTSTRAP to host or linux-arm64.');
    return;
  }
  runAdapterConformance(
    'compiled bootstrap ($target)',
    () => CompiledBootstrapAdapter(target, bootstrap: 'test/bootstrap/conformance_bootstrap.dart'),
  );
}
