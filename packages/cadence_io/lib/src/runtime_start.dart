/// The start and the stop of a cadence app on a runtime of `dart:io`. Each server adapter uses these parts.
library;

import 'dart:async';
import 'dart:io';

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';

/// The exit code for an error in the configuration: `EX_CONFIG` of `sysexits.h`.
///
/// A server exits with this code when the app does not build.
const exitConfig = 78;

/// The default limit of the time to stop a server. The `stop` method of each server waits this long at most.
const defaultShutdownTimeout = Duration(seconds: 10);

/// Builds the app with [build] for the [runtime], for example `shelf`.
///
/// The steps are:
///
/// 1. Call [build]. If it throws, the result is a `Fail` with `Unexpected`.
/// 2. Refuse an authenticator that trusts the claims of a gateway. The [runtime] has no gateway that verifies them.
/// 3. If the result is a `Fail` and you give [errors], write the [title] and each issue to [errors].
///
/// The default [title] is `The app did not build.`. This function does not throw.
Future<Checked<App<R, D>>> buildForRuntime<R, D>(
  FutureOr<Checked<App<R, D>>> Function() build, {
  required String runtime,
  StringSink? errors,
  String title = 'The app did not build.',
}) async {
  Checked<App<R, D>> built;
  try {
    built = await build();
  } on Object catch (error, stackTrace) {
    built = Fail(Issues.single(Unexpected(error, stackTrace)));
  }
  if (built case Pass(value: final app)) {
    if (refuseGatewayTrustOf(app, runtime: runtime) case Fail(:final issues)) {
      built = Fail<App<R, D>>(issues);
    }
  }
  if ((built, errors) case (Fail(:final issues), final sink?)) _writeIssues(sink, title, issues);
  return built;
}

/// Makes the outbox relay of the [app] with the options of [relay]. The relay does not start.
///
/// The result is `null` in these conditions:
///
/// - [relay] is `null`.
/// - [jobs] is `true`, and the app has the built-in job `cadence.outbox_relay`. That job delivers the entries.
///
/// The relay writes a line to [out] for each batch with entries, and the issues of each failure to [errors]. See
/// [writeRelayBatch]. If the app has no outbox or no unit of work, writes the issues to [errors], and gives a `Fail`.
/// Give the result to [startRelayWorker]. This function does not throw.
Checked<RelayWorker<R, D>?> relayWorkerOf<R, D>(
  App<R, D> app, {
  required RelayOptions? relay,
  required bool jobs,
  required StringSink out,
  required StringSink errors,
}) {
  if (relay == null) return const Pass(null);
  if (jobs && app.jobRegistry.jobs.any((job) => job.name == RelayJobOptions.name)) return const Pass(null);
  switch (OutboxRelay.of(
    app,
    batch: relay.batch,
    lease: relay.lease,
    eagerGrace: relay.eagerGrace,
    retry: relay.retry,
  )) {
    case Fail(:final issues):
      _writeIssues(errors, 'The outbox relay did not start.', issues);
      return Fail(issues);
    case Pass(:final value):
      return Pass(
        RelayWorker<R, D>(
          value,
          idle: relay.idle,
          wake: relay.wake,
          onBatch: (result) => writeRelayBatch(result, out, errors),
        ),
      );
  }
}

/// Starts the [worker] of [relayWorkerOf], and writes a line about the relay to [out].
///
/// If [worker] is `null` and [relay] is not `null`, the built-in job `cadence.outbox_relay` delivers the entries.
/// Then [out] gets a line that tells it. If both are `null`, this function does nothing. This function does not
/// throw.
void startRelayWorker(
  RelayWorker<Object?, Object?>? worker, {
  required RelayOptions? relay,
  required StringSink out,
}) {
  if (worker != null) {
    worker.start();
    out.writeln('Outbox relay: batch ${worker.relay.batch}, idle ${worker.idle.inMilliseconds} ms');
  } else if (relay != null) {
    out.writeln('Outbox relay: the job ${RelayJobOptions.name}');
  }
}

/// Writes the [result] of one batch of the outbox relay.
///
/// - If the claim failed, writes the issues to [errors].
/// - If the batch had entries, writes the report to [out], and the issues of each entry that failed to [errors].
/// - If the batch had no entries, writes nothing.
void writeRelayBatch(Checked<RelayReport> result, StringSink out, StringSink errors) {
  switch (result) {
    case Fail(:final issues):
      _writeIssues(errors, 'The outbox relay did not claim a batch.', issues);
    case Pass(value: final report) when report.claimed > 0:
      out.writeln('Outbox relay: $report');
      for (final MapEntry(key: id, value: issues) in report.failures.entries) {
        _writeIssues(errors, 'The outbox relay did not deliver $id.', issues);
      }
    case Pass():
      break;
  }
}

/// Gives the signals that stop a server: `SIGINT`, and `SIGTERM` if the platform is not Windows.
///
/// Windows has no `SIGTERM` that a process can watch. Thus on Windows, only `SIGINT` (Ctrl+C) stops the server. If you
/// cancel the subscription, the stream stops to watch the signals.
Stream<ProcessSignal> stopSignals() {
  final controller = StreamController<ProcessSignal>();
  final subscriptions = [
    for (final signal in [ProcessSignal.sigint, if (!Platform.isWindows) ProcessSignal.sigterm])
      signal.watch().listen(controller.add),
  ];
  controller.onCancel = () async {
    for (final subscription in subscriptions) {
      await subscription.cancel();
    }
  };
  return controller.stream;
}

/// Writes the [title] with the number of [issues], and then one line for each issue.
void _writeIssues(StringSink sink, String title, Issues issues) {
  sink.writeln('$title Issues: ${issues.length}.');
  for (final issue in issues) {
    sink.writeln('  - ${issue.describe()}');
  }
}
