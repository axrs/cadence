/// Runs the jobs of the recipe on AWS Lambda, from the SQS batches of the queue of the jobs.
///
/// The job runner writes the progress and the final state of each operation to the store of the operations.
library;

import 'package:cadence_lambda/cadence_lambda.dart';
import 'package:cookbook_export_operation/app.dart';
import 'package:cookbook_export_operation/orders.dart';

Future<void> main() async {
  await LambdaRuntime.fromEnvironment().serveJobs(init: () async => buildOrdersApp(OrdersRoot()));
}
