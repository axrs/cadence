/// The bootstrap of the deploy test on AWS Lambda, with the custom runtime `provided.al2023`.
///
/// The environment variable `CADENCE_SERVE` chooses the loop. The templates of `cadence infra export` set it:
///
/// - `http`, the default: the function serves the events of the HTTP API and of the WebSocket API.
/// - `jobs`: the function runs the jobs of SQS.
library;

import 'dart:io';

import 'package:aws_deploy/deploy_app.dart';
import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_lambda/cadence_lambda.dart';

Future<void> main() async {
  final runtime = LambdaRuntime.fromEnvironment();
  Future<Checked<App<DeployRoot, DeployRoot>>> init() async => lambdaRoot(Platform.environment).andThen(buildDeployApp);
  final served = switch (Platform.environment['CADENCE_SERVE']) {
    'jobs' => runtime.serveJobs<DeployRoot, DeployRoot>(init: init),
    _ => runtime.serve<DeployRoot, DeployRoot>(init: init),
  };
  if (await served case Fail(:final issues)) {
    stderr.writeln(issues.describe());
    exit(1);
  }
}
