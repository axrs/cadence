/// The graceful stop of a server: the count of open requests, the limit of the time to stop, and the stop on a signal.
library;

import 'dart:async';
import 'dart:io';

import 'package:cadence/cadence.dart';

import 'runtime_start.dart';
import 'served_sockets.dart';

/// The requests that a server started and did not answer yet.
///
/// ```dart
/// final open = OpenRequests();
/// server.listen((request) => open.track(answer(request)));
/// ```
final class OpenRequests {
  final Set<Future<void>> _open = {};

  /// The number of requests that did not complete.
  int get count => _open.length;

  /// Counts [answer] until it completes, and gives [answer].
  ///
  /// If [answer] completes with an error, the count also goes down. This method does not throw.
  Future<T> track<T>(Future<T> answer) {
    final done = answer.then<void>((_) {}, onError: (Object _) {});
    _open.add(done);
    unawaited(done.whenComplete(() => _open.remove(done)));
    return answer;
  }

  /// Completes when no request is open. It also waits for the requests that start while it waits.
  ///
  /// The future does not complete with an error.
  Future<void> done() async {
    while (_open.isNotEmpty) {
      await Future.wait([..._open]);
    }
  }
}

/// The limit of the time to stop a server. The steps of the stop share the [timeout].
///
/// ```dart
/// final deadline = StopDeadline(timeout);
/// final drained = await deadline.finishWork(open: open, afterResponse: afterResponse, sockets: sockets);
/// final stopped = await deadline.stopWorkers(jobs: jobs, relay: relay);
/// ```
final class StopDeadline {
  /// Starts the clock of the [timeout].
  StopDeadline(this.timeout);

  /// The time that all steps share.
  final Duration timeout;

  final Stopwatch _watch = Stopwatch()..start();

  /// The time that is left. It is never less than zero.
  Duration get left {
    final rest = timeout - _watch.elapsed;
    return rest < .zero ? .zero : rest;
  }

  /// Waits for [step] for the time that is [left].
  ///
  /// Gives `true` if [step] finished in the time. Gives `false` if the time ended or [step] failed. This method does
  /// not throw.
  Future<bool> wait(Future<void> Function() step) async {
    try {
      await step().timeout(left);
      return true;
    } on Object {
      return false;
    }
  }

  /// Waits for the [open] requests, then for the closes of the [sockets], then for the [afterResponse] work.
  ///
  /// The [sockets] get their close at the start. A request can open a socket during the wait, so the method closes the
  /// [sockets] again after the requests. If one step does not finish in the time, gives `false`, and does not wait for
  /// the next steps.
  Future<bool> finishWork({
    required OpenRequests open,
    required AfterResponseQueue afterResponse,
    ServedSockets? sockets,
  }) async {
    unawaited(wait(() async => sockets?.close()));
    return await wait(open.done) && await wait(() async => sockets?.stop()) && await wait(afterResponse.drain);
  }

  /// Stops the [jobs] and the [relay] at the same time. Each one gets the time that is [left].
  ///
  /// Gives `false` if one of them stopped work that did not finish. Else gives `true`.
  Future<bool> stopWorkers({JobWorkers<Object?, Object?>? jobs, RelayWorker<Object?, Object?>? relay}) async {
    final stopped = await Future.wait([?jobs?.stop(timeout: left), ?relay?.stop(timeout: left)]);
    return !stopped.contains(false);
  }
}

/// A server that started, and that can stop with grace. `CadenceShelfServer`, `CadenceRelicServer`, `ServerWorker` and
/// `CadenceHost` are running servers.
abstract interface class RunningServer {
  /// The number of requests that the server did not answer yet.
  int get openRequests;

  /// The queue of the after-response work of the requests.
  AfterResponseQueue get afterResponse;

  /// Stops the server, and lets the work that started finish in [timeout] at most.
  ///
  /// Gives `false` if the server stopped work that did not finish. Else gives `true`. This method does not throw.
  Future<bool> stop({Duration timeout = defaultShutdownTimeout});
}

/// Stops [server] after the stop [signal], and writes the steps for an operator.
///
/// The steps are:
///
/// 1. Write the [signal], the open requests and the after-response work to [out].
/// 2. Stop [server] with the [timeout].
/// 3. If work did not finish, write a line to [err].
/// 4. Write `Stopped.` to [out].
///
/// The default [out] is the standard output, and the default [err] is the standard error. This function does not
/// throw.
Future<bool> stopOnSignal(
  RunningServer server,
  ProcessSignal signal, {
  Duration timeout = defaultShutdownTimeout,
  StringSink? out,
  StringSink? err,
}) async {
  final output = out ?? stdout;
  output.writeln(
    'Stopping on $signal: ${server.openRequests} open requests, ${server.afterResponse.pending} after-response works.',
  );
  final finished = await server.stop(timeout: timeout);
  if (!finished) (err ?? stderr).writeln('The server stopped work that did not finish in $timeout.');
  output.writeln('Stopped.');
  return finished;
}

/// Waits for `SIGINT` or `SIGTERM`, stops [server] with [stopOnSignal], and stops the process with the exit code 0.
///
/// The [shutdownTimeout] is the limit of the time to stop. Windows has no `SIGTERM`, so there only `SIGINT` (Ctrl+C)
/// stops the server.
Future<Never> serveUntilStopped(RunningServer server, {Duration shutdownTimeout = defaultShutdownTimeout}) async {
  final signal = await stopSignals().first;
  await stopOnSignal(server, signal, timeout: shutdownTimeout);
  exit(0);
}
