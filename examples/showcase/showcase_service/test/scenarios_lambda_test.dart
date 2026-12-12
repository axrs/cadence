import 'package:cadence_lambda_test/cadence_lambda_test.dart';

import 'support/scenario_runner.dart';

void main() {
  runShowcaseScenarios('API Gateway v1', LambdaV1Adapter.new, decodesPath: true);
  runShowcaseScenarios('API Gateway v2', LambdaV2Adapter.new);
  runShowcaseScenarios('Function URLs', FunctionUrlAdapter.new);
  runShowcaseScenarios('an Application Load Balancer', AlbAdapter.new);
}
