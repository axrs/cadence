/// A server in the conformance suite of the servers, and the options of its start.
library;

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_io/cadence_io.dart';
import 'package:test_api/scaffolding.dart' show addTearDown;

/// The options of a start of a [ServerUnderTest].
final class ServerStart {
  /// Makes the options. If you do not give [out] or [err], the server writes to a new `StringBuffer`.
  ServerStart({StringSink? out, StringSink? err, this.idle, this.jobs = false, this.relay})
    : out = out ?? StringBuffer(),
      err = err ?? StringBuffer();

  /// The sink of the start lines of the server.
  final StringSink out;

  /// The sink of the issues of the server.
  final StringSink err;

  /// If not `null`, the server closes a kept-alive connection that waits longer than this time.
  ///
  /// If `null`, the server uses its default limits.
  final Duration? idle;

  /// If `true`, the server runs the job workers of the app.
  final bool jobs;

  /// If not `null`, the server runs the outbox relay of the app with these options.
  final RelayOptions? relay;

  /// The time limits of the server: the [idle] time if you give it, else the standard limits.
  ServerTimeouts get timeouts => switch (idle) {
    null => .standard,
    final idle => ServerTimeouts(idle: idle),
  };
}

/// A server in a conformance test: it serves an [App] on a port of the loopback address.
///
/// The suite makes a new server for each start, calls [start] one time, and calls [close] at the end of the test.
abstract interface class ServerUnderTest {
  /// Starts the server for [app] on a free port of the loopback address, with the [options]. Gives the port.
  ///
  /// If the server does not start, gives the `Fail` of the start. A server that runs no workers ignores the `jobs`
  /// and the `relay` of the [options].
  Future<Checked<int>> start(App<Object?, Object?> app, ServerStart options);

  /// The server after [start]. Its `stop` lets the open work finish, and then closes the server.
  RunningServer get running;

  /// The job workers of the server, or `null` if the server runs no job workers.
  JobWorkers<Object?, Object?>? get jobs;

  /// The outbox relay of the server, or `null` if the server runs no relay.
  RelayWorker<Object?, Object?>? get relay;

  /// Stops the server and its workers at once. The open work does not finish.
  ///
  /// If the server did not start, this method does nothing. You can call it more than one time.
  Future<void> close();
}

/// Makes a server with [underTest], starts it for [app], and closes it at the end of the test.
///
/// Gives the server and the result of its start.
Future<(ServerUnderTest, Checked<int>)> startForTest(
  ServerUnderTest Function() underTest,
  App<Object?, Object?> app, {
  ServerStart? options,
}) async {
  final server = underTest();
  final started = await server.start(app, options ?? ServerStart());
  addTearDown(server.close);
  return (server, started);
}

/// Starts a server as [startForTest] does, and gives the server and its port.
Future<(ServerUnderTest, int)> startedForTest(
  ServerUnderTest Function() underTest,
  App<Object?, Object?> app, {
  ServerStart? options,
}) async {
  final (server, started) = await startForTest(underTest, app, options: options);
  return (server, started.valueOrNull!);
}
