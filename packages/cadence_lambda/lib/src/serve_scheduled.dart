/// A Lambda function that only runs the outbox relay on a schedule.
library;

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';

import 'invocation.dart';
import 'lambda_runtime.dart';

/// Gives the Data of the [report]: the numbers of claimed, delivered and failed entries, and the ids of the dead
/// entries.
Map<String, Object?> relayReportData(RelayReport report) => {
  'claimed': report.claimed,
  'delivered': report.delivered,
  'failed': report.failed,
  'dead': [...report.dead],
};

/// Serves a function that only runs the outbox relay.
extension ServeScheduled on LambdaRuntime {
  /// Calls [run] for each invocation, and gives its `RelayReport` as the response.
  ///
  /// Use it for a function that only runs the relay, for example on an EventBridge schedule each minute. The runtime
  /// does not read the event. The runtime calls `init` one time, for example to make an `OutboxRelay` with the work
  /// and the effects of the app. The function needs no routes and no authentication.
  ///
  /// A function that serves jobs with `serveJobs` runs the relay already, because the relay is the built-in job
  /// `cadence.outbox_relay`. If [run] gives a `Fail`, the runtime sends the issues to `/invocation/{id}/error`. See
  /// `serveInvocations` for the loop. This method does not throw.
  Future<Checked<void>> serveScheduled<S>({
    required LambdaInit<S> init,
    required Future<Checked<RelayReport>> Function(S state, Invocation invocation) run,
  }) => serveInvocations<S>(
    init: init,
    handle: (state, invocation) async => switch (await run(state, invocation)) {
      Pass(:final value) => Pass(LambdaReply(relayReportData(value))),
      Fail(:final issues) => Fail(issues),
    },
  );
}
