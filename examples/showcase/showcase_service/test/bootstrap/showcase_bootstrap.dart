// A test starts this program. The file is not a test.
// ignore_for_file: prefer-correct-test-file-name
/// The bootstrap of the showcase on the custom runtime of Lambda.
///
/// `scenarios_compiled_bootstrap_test.dart` compiles this file, runs the binary against `FakeRuntimeApiServer`, and
/// sends the scenarios as events of API Gateway v2.
library;

import 'package:cadence/cadence.dart';
import 'package:cadence_lambda/cadence_lambda.dart';
import 'package:showcase_service/showcase_service.dart';

Future<void> main() async {
  await LambdaRuntime.fromEnvironment().serve(
    init: () => buildShowcaseApp(
      ShowcaseRoot(),
      observability: Observability(logs: LogPolicy.json(write: (_) {})),
    ),
  );
}
