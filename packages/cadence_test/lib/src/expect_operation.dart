/// One check of a long-running operation, from the `202` to its final status.
library;

import 'package:cadence_contract/cadence_contract.dart';
import 'package:matcher/expect.dart';

import 'mk_app.dart';
import 'mk_request.dart';
import 'mk_response.dart';
import 'response_matchers.dart';

/// Runs the jobs of the operation that the response [started] gave, reads its status, and checks its [state].
///
/// The [started] response must be a `202` with a `Location`. The function runs the jobs of the [app] until each job
/// is settled. Then it sends `GET` to the `Location`. If the endpoint needs a caller, give [sign], which adds the
/// credentials to the request. The function gives the status, so that the test can check the other values.
///
/// ```dart
/// final res = await app.send(MkRequest.post('/exports/2026-11'));
/// final status = await expectOperation(app, res);
/// expect(status.location, Uri.parse('/files/orders-2026-11.csv'));
/// ```
Future<OperationStatus> expectOperation<D>(
  MkApp<D> app,
  MkResponse started, {
  Object state = OperationState.succeeded,
  MkRequest Function(MkRequest request)? sign,
}) async {
  expect(started, hasStatus(202), reason: 'An operation starts with 202.');
  final location = started.headers.first('location');
  expect(location, isNotNull, reason: 'The 202 of an operation has a Location.');
  await app.jobs.runUntilSettled();
  final request = MkRequest.get(location!);
  final res = await app.send(sign == null ? request : sign(request));
  expect(res, hasStatus(200), reason: 'GET $location gives the status of the operation.');
  final status = OperationStatus.contract.parse(res.data);
  expect(status, isA<Pass<OperationStatus>>(), reason: 'The status obeys OperationStatus.contract.');
  final value = status.valueOrNull!;
  expect(value.state, state, reason: 'The state of the operation $location.');
  return value;
}
