/// The start and the stop of a cadence app on dart_frog, with its jobs, its outbox relay and its after-response work.
library;

import 'dart:async';
import 'dart:io';

import 'package:cadence/cadence.dart' hide RequestContext;
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_io/cadence_io.dart';
import 'package:dart_frog/dart_frog.dart';

import 'cadence_app.dart';
import 'cadence_provider.dart';
import 'frog_server.dart';

/// A cadence app on dart_frog, with the workers that run beside the requests.
///
/// dart_frog makes the server, and the middleware builds the app at the first request. Thus a server needs one
/// object for the middleware and for the start: this host. Make it one time, in a library of the project:
///
/// ```dart
/// // lib/host.dart
/// final host = CadenceHost<ShopRoot, ShopDeps>(buildShop, jobs: true, relay: const RelayOptions());
///
/// // routes/_middleware.dart
/// Handler middleware(Handler handler) => handler.use(host.provider);
///
/// // main.dart
/// Future<HttpServer> run(Handler handler, InternetAddress ip, int port) => host.run(handler, ip, port);
/// ```
///
/// [run] builds the app before the server opens. If the app builds, it starts the job workers if [jobs] is `true`,
/// and the outbox relay if you give [relay]. If the build fails, the server opens, and each request gets `503`.
final class CadenceHost<R, D> implements RunningServer {
  /// Makes the host of the app that the build function gives.
  ///
  /// The [clientIp] strategy decides the address of each client. The default trusts no header. The host writes
  /// the start lines to [out], and the issues to [err]. The defaults are the standard output and the standard error.
  CadenceHost(
    this._build, {
    this.clientIp = const ClientIp.socket(),
    this.jobs = false,
    this.relay,
    StringSink? out,
    StringSink? err,
  }) : _out = out,
       _err = err;

  final FutureOr<Checked<App<R, D>>> Function() _build;

  final StringSink? _out;

  final StringSink? _err;

  StringSink get _output => _out ?? stdout;

  StringSink get _errors => _err ?? stderr;

  /// The strategy that decides the address of each client and whether the client used HTTPS.
  final ClientIp clientIp;

  /// Whether the host runs the jobs of the app.
  final bool jobs;

  /// The options of the outbox relay, or `null` if the host runs no relay.
  final RelayOptions? relay;

  /// The queue of the after-response work of the requests, for example the `afterCommit` effects.
  @override
  final AfterResponseQueue afterResponse = AfterResponseQueue();

  Future<Checked<App<R, D>>>? _app;

  JobWorkers<R, D>? _workers;

  RelayWorker<R, D>? _relayWorker;

  /// The workers and the scheduler of the jobs, or `null` if the host does not run the jobs.
  JobWorkers<R, D>? get workers => _workers;

  /// The outbox relay, or `null` if the host does not run a relay.
  RelayWorker<R, D>? get relayWorker => _relayWorker;

  /// The middleware that provides the app to each request. Give it to `handler.use` in `routes/_middleware.dart`.
  ///
  /// The host counts the open requests, so that [stop] can wait for them.
  late final Middleware provider = _counted(
    cadenceProvider<R, D>(
      app,
      onFail: (_) {},
      afterResponse: afterResponse,
      clientIp: clientIp,
    ),
  );

  final OpenRequests _open = OpenRequests();

  /// The number of requests that the [provider] did not answer yet.
  @override
  int get openRequests => _open.count;

  /// Gives a middleware that counts the open requests of [inner].
  Middleware _counted(Middleware inner) => (handler) {
    final served = inner(handler);
    return (context) => _open.track(Future.sync(() => served(context)));
  };

  /// Builds the app one time, and gives the result. If the build fails or throws, writes the issues one time.
  ///
  /// This method does not throw.
  ///
  /// If the build fails or throws, gives a `Fail` with the issues.
  Future<Checked<App<R, D>>> app() => _app ??= buildForRuntime(
    _build,
    runtime: dartFrogSource,
    err: _errors,
    title: 'The cadence app did not build, so each request gets 503.',
  );

  /// Builds the app, and starts the job workers and the outbox relay.
  ///
  /// If the build fails, or the relay does not start, gives the `Fail` and starts no worker. This method does not
  /// throw. Do not call it two times.
  Future<Checked<App<R, D>>> start() async {
    final built = await app();
    final App<R, D> value;
    switch (built) {
      case Fail():
        return built;
      case Pass(value: final app):
        value = app;
    }
    switch (relayWorkerOf(value, relay: relay, jobs: jobs, out: _output, err: _errors)) {
      case Fail(:final issues):
        return Fail(issues);
      case Pass(value: final worker):
        _relayWorker = worker;
        startRelayWorker(worker, relay: relay, out: _output);
    }
    _workers = jobWorkersOf(value, jobs: jobs, err: _errors);
    startJobWorkers(_workers, out: _output);
    return built;
  }

  /// Lets the open work finish, and stops the workers:
  ///
  /// 1. The open requests of the [provider] finish.
  /// 2. The after-response work of the requests finishes.
  /// 3. The job workers and the relay stop, and the attempts and the batch that started finish.
  ///
  /// The steps share the [timeout]. Gives `false` if work did not finish in the time. Else gives `true`. This method
  /// does not throw.
  @override
  Future<bool> stop({Duration timeout = defaultShutdownTimeout}) async {
    final deadline = StopDeadline(timeout);
    final answered = await deadline.wait(_open.done);
    final drained = await deadline.wait(afterResponse.drain);
    final stopped = await deadline.stopWorkers(jobs: _workers, relay: _relayWorker);
    return answered && drained && stopped;
  }

  /// Serves [handler] with the `serve` function of dart_frog on [ip] and [port], and gives the server. Call [start]
  /// first.
  ///
  /// The server applies the time limits of each connection:
  ///
  /// - The [timeouts] set the idle time of a kept-alive connection. The default is 60 seconds.
  /// - If a client does not read a response of the app for longer than the `write` time of the app, the server
  ///   closes the connection.
  ///
  /// If the port does not open, gives a `Fail` with `Unavailable`. This method does not throw.
  Future<Checked<HttpServer>> serve(
    Handler handler,
    InternetAddress ip,
    int port, {
    ServerTimeouts timeouts = .standard,
  }) => serveFrog(handler, ip, port, timeouts: timeouts);

  /// Starts the host with [start], and serves [handler] with [serve] on [ip] and [port].
  ///
  /// Use it as the `run` function of `main.dart`. The [timeouts] set the idle time of a kept-alive connection. If the
  /// port does not open, the method writes the reason to the standard error, and the process exits with the code `1`.
  ///
  /// If [stopOnSignals] is `true`, the process stops on `SIGINT` or `SIGTERM`. The server closes, and the open work
  /// finishes in [shutdownTimeout] at most. Then the process exits with the code `0`. Windows has no `SIGTERM`, so
  /// there only `SIGINT` (Ctrl+C) stops the server.
  Future<HttpServer> run(
    Handler handler,
    InternetAddress ip,
    int port, {
    bool stopOnSignals = true,
    Duration shutdownTimeout = defaultShutdownTimeout,
    ServerTimeouts timeouts = .standard,
  }) async {
    await start();
    final server = _orExit(await serve(handler, ip, port, timeouts: timeouts), ip, port);
    _output.writeln('Client IP: $clientIp');
    if (stopOnSignals) unawaited(stopSignals().first.then((signal) => _stopOn(signal, server, shutdownTimeout)));
    return server;
  }

  /// Gives the server of [served]. If the port did not open, writes the reason, and exits with the code `1`.
  HttpServer _orExit(Checked<HttpServer> served, InternetAddress ip, int port) {
    switch (served) {
      case Pass(value: final server):
        return server;
      case Fail(:final issues):
        _errors.writeln(
          'The server did not open ${ip.address}:$port: ${issues.map((issue) => issue.describe()).join(' ')}',
        );
        exit(1);
    }
  }

  /// Stops the [server] and the host after [signal], and exits with the code `0`.
  Future<void> _stopOn(ProcessSignal signal, HttpServer server, Duration shutdownTimeout) async {
    _output.writeln('Stopping on $signal: $openRequests open requests, ${afterResponse.pending} after-response works.');
    // Close the server with no force first. It takes no new connection, and the open requests finish.
    final closing = server.close();
    if (!await stop(timeout: shutdownTimeout)) {
      _errors.writeln('The server stopped work that did not finish in $shutdownTimeout.');
    }
    await server.close(force: true);
    await closing.catchError((Object _) {});
    _output.writeln('Stopped.');
    exit(0);
  }
}
