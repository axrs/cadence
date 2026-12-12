// A test starts this program. The file is not a test.
// ignore_for_file: prefer-correct-test-file-name
/// The bootstrap of the compiled check: it serves `conformanceApp()` on the custom runtime of Lambda.
///
/// `compiled_bootstrap_test.dart` compiles this file, runs the binary against `FakeRuntimeApiServer`, and sends the
/// conformance requests as events of API Gateway v2.
library;

import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_lambda/cadence_lambda.dart';
import 'package:cadence_test/cadence_test.dart';

Future<void> main() async {
  await LambdaRuntime.fromEnvironment().serve(init: () => Pass(conformanceApp()));
}
