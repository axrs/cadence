import 'package:cadence_lambda_test/cadence_lambda_test.dart';
import 'package:cadence_test/cadence_test.dart';

void main() {
  runAdapterConformance('LambdaV1Adapter', LambdaV1Adapter.new);
  runAdapterConformance('LambdaV2Adapter', LambdaV2Adapter.new);
  runAdapterConformance('FunctionUrlAdapter', FunctionUrlAdapter.new);
  runAdapterConformance('AlbAdapter', AlbAdapter.new);
}
