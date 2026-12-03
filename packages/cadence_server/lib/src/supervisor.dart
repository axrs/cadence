/// The supervisor of the worker processes, and the backoff of a restart.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

/// The time to wait before the supervisor starts a worker again.
///
/// The first wait is [first]. Each next wait is two times the wait before it, to a maximum of [most]. If the worker
/// stayed up for [healthy] or more, the wait goes back to [first].
final class RestartBackoff {
  /// Makes a backoff. The defaults are 100 ms, 30 seconds and one minute.
  RestartBackoff({
    this.first = const Duration(milliseconds: 100),
    this.most = const Duration(seconds: 30),
    this.healthy = const Duration(minutes: 1),
  }) : _next = first;

  /// The first wait.
  final Duration first;

  /// The longest wait.
  final Duration most;

  /// The time up after which the wait goes back to [first].
  final Duration healthy;

  Duration _next;

  /// Gives the wait before the next start of a worker that stayed up for [upTime].
  Duration next(Duration upTime) {
    if (upTime >= healthy) _next = first;
    final wait = _next;
    _next = Duration(microseconds: min(_next.inMicroseconds * 2, most.inMicroseconds));
    return wait;
  }
}

/// Starts the worker with the [index], for example with `Process.start`.
typedef SpawnWorker = Future<Process> Function(int index);

/// Starts the worker processes, sends their output to this process, and starts a worker again when it exits.
///
/// The supervisor starts the worker 0 first. If it exits before it writes the line `Worker 0 listening on …`, the
/// app did not build or the port did not open. Then [run] gives the exit code of the worker, and the supervisor
/// starts no other worker. Thus the issues of the build show one time, and the supervisor does not start a worker
/// again in a loop.
///
/// After the worker 0 is ready, the supervisor starts the other workers. When a worker exits, the supervisor writes
/// its exit code to the error output, waits for the time of its [RestartBackoff], and starts it again. The other workers
/// continue to serve.
final class Supervisor {
  /// Makes a supervisor of [workers] processes, which [spawn] starts.
  ///
  /// The supervisor writes its own lines and the standard output of each worker to [out], and the standard error of
  /// each worker to [err]. The defaults are the standard output and the standard error of this process.
  ///
  /// The supervisor calls [onReady] one time, when the worker 0 is ready.
  Supervisor({required this.workers, required this.spawn, this.onReady, StringSink? out, StringSink? err})
    : _out = out ?? stdout,
      _err = err ?? stderr;

  /// The number of worker processes.
  final int workers;

  /// Starts one worker process.
  final SpawnWorker spawn;

  /// The function that the supervisor calls when the worker 0 is ready, or `null`.
  final void Function()? onReady;

  final StringSink _out;
  final StringSink _err;
  final Map<int, Process> _running = {};
  final Completer<int> _done = Completer();
  var _stopping = false;

  /// The processes that run now, by the index of the worker.
  Map<int, Process> get running => .unmodifiable(_running);

  final Map<int, Uri> _urls = {};

  /// The address of each worker that is ready, by the index of the worker. A worker is ready after it writes the
  /// line `Worker <n> listening on <url>`, and until it exits.
  Map<int, Uri> get urls => .unmodifiable(_urls);

  /// Starts the workers, and gives an exit code when the supervisor stops.
  ///
  /// If the worker 0 does not get ready, gives its exit code, or 1 if the code is 0. This method does not throw.
  Future<int> run() async {
    final ready = Completer<bool>();
    await _start(0, ready: ready);
    if (!await ready.future) return _done.future;
    onReady?.call();
    for (var index = 1; index < workers; index++) {
      await _start(index);
    }
    return _done.future;
  }

  Future<void> _start(int index, {Completer<bool>? ready, RestartBackoff? backoff}) async {
    final restarts = backoff ?? RestartBackoff();
    final process = await _spawned(index, ready, restarts);
    if (process == null) return;
    if (_stopping && ready == null) {
      process.kill(.sigkill);
      return;
    }
    _running[index] = process;
    final up = Stopwatch()..start();
    _out.writeln('Worker $index started with the pid ${process.pid}.');
    final pipes = Future.wait([_readOutput(index, process, ready), _readErrors(process)]);
    unawaited(
      process.exitCode.then(
        (code) => _onExit(index, process, (pipes: pipes, ready: ready, restarts: restarts, up: up, code: code)),
      ),
    );
  }

  /// Starts the process of the worker [index].
  ///
  /// If the process does not start, writes the error, and gives `null`. Then the worker 0 finishes the run with
  /// [ready], and the [restarts] try again.
  Future<Process?> _spawned(int index, Completer<bool>? ready, RestartBackoff restarts) async {
    try {
      return await spawn(index);
    } on Object catch (error) {
      _err.writeln('The supervisor did not start the worker $index: $error');
      if (ready != null) _finish(1, ready);
      _again(index, restarts, .zero);
      return null;
    }
  }

  /// A worker can write bytes that are not UTF-8, for example from native code. Do not stop the supervisor for them.
  static const _decoder = Utf8Decoder(allowMalformed: true);

  /// Writes each line of the output of the worker [index] to the output of the supervisor.
  ///
  /// The first line with the address of the worker completes [ready] with `true`.
  Future<void> _readOutput(int index, Process process, Completer<bool>? ready) => process.stdout
      .transform(_decoder)
      .transform(const LineSplitter())
      .listen((line) {
        _out.writeln(line);
        final prefix = 'Worker $index listening on ';
        if (line.startsWith(prefix)) {
          // The worker and the code that it runs share the stdout. Thus take the first URL of each start only, and
          // only with a loopback host. A later line cannot send the secret of the worker to another host.
          if (!_urls.containsKey(index)) {
            if (localUri(line.substring(prefix.length)) case final url?) _urls[index] = url;
          }
          if (ready != null && !ready.isCompleted) ready.complete(true);
        }
      })
      .asFuture<void>()
      .catchError(_ignore);

  /// Writes each line of the errors of the worker [process] to the errors of the supervisor.
  Future<void> _readErrors(Process process) => process.stderr
      .transform(_decoder)
      .transform(const LineSplitter())
      .listen(_err.writeln)
      .asFuture<void>()
      .catchError(_ignore);

  /// Continues after the worker [process] of the [index] exited with the code of the [state].
  ///
  /// If the worker did not get ready, finishes the run. Else, if the supervisor does not stop, starts the worker again.
  Future<void> _onExit(int index, Process process, _Exit state) async {
    final (:pipes, :ready, :restarts, :up, :code) = state;
    // Write all output of the worker before the supervisor continues. A process that the worker started can
    // keep the pipes open, so wait for a short time only.
    await pipes.timeout(const Duration(seconds: 5), onTimeout: () => []).catchError((Object _) => <void>[]);
    if (_running[index] == process) {
      _running.remove(index);
      _urls.remove(index);
    }
    if (ready != null && !ready.isCompleted) return _finish(code == 0 ? 1 : code, ready);
    if (_stopping) return;
    _err.writeln('The worker $index (pid ${process.pid}) exited with the code $code.');
    _again(index, restarts, up.elapsed);
  }

  /// Stops to start workers, sends `SIGTERM` to each worker, and waits for them to exit in [timeout] at most.
  ///
  /// After [timeout], kills each worker that still runs. Then [run] gives the exit code 0. Gives `true` if each
  /// worker exited before the limit. Windows has no `SIGTERM`, so there each worker stops at once. This method does
  /// not throw.
  Future<bool> stop({required Duration timeout}) async {
    _stopping = true;
    final processes = [..._running.values];
    for (final process in processes) {
      process.kill();
    }
    var stopped = true;
    try {
      await Future.wait([for (final process in processes) process.exitCode]).timeout(timeout);
    } on Object {
      stopped = false;
      for (final process in processes) {
        process.kill(.sigkill);
      }
    }
    if (!_done.isCompleted) _done.complete(0);
    return stopped;
  }

  void _again(int index, RestartBackoff backoff, Duration upTime) {
    if (_stopping) return;
    final wait = backoff.next(upTime);
    _out.writeln('The supervisor starts the worker $index again in ${wait.inMilliseconds} ms.');
    Timer(wait, () {
      if (!_stopping) unawaited(_start(index, backoff: backoff));
    });
  }

  void _finish(int code, Completer<bool> ready) {
    _stopping = true;
    ready.complete(false);
    if (!_done.isCompleted) _done.complete(code);
  }
}

/// Ignores an error of the output of a worker. An error of a pipe must not stop the supervisor.
void _ignore(Object _) {}

/// Gives the URL in [text] if its host is a loopback address or `localhost`. Else gives `null`.
///
/// The supervisor sends the secret of a worker to the URL of the worker. Thus it accepts only a URL on this computer.
Uri? localUri(String text) {
  final url = Uri.tryParse(text.trim());
  if (url == null || !url.hasAuthority) return null;
  final host = url.host.toLowerCase();
  if (host == 'localhost') return url;
  return (InternetAddress.tryParse(host)?.isLoopback ?? false) ? url : null;
}

/// The state of one start of a worker when its process exits.
///
/// The `pipes` future ends when the supervisor has read the output and the errors of the worker. The `code` is the exit
/// code of the process.
typedef _Exit = ({
  Future<List<void>> pipes,
  Completer<bool>? ready,
  RestartBackoff restarts,
  Stopwatch up,
  int code,
});
