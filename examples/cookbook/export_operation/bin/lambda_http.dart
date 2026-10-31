/// Serves the routes of the recipe on AWS Lambda, behind API Gateway.
///
/// Deploy this function and `bin/lambda_jobs.dart` with stores in a database, for example `PgJobStore` and
/// `PgOperationStore`. A job store that sends each job to SQS starts the job function.
library;

import 'package:cadence_lambda/cadence_lambda.dart';
import 'package:cookbook_export_operation/app.dart';
import 'package:cookbook_export_operation/orders.dart';

Future<void> main() async {
  await LambdaRuntime.fromEnvironment().serve(init: () async => buildOrdersApp(OrdersRoot()));
}
