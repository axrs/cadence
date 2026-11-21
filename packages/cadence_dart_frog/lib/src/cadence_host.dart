/// The start and the stop of a cadence app on dart_frog, with its jobs, its outbox relay and its after-response work.
library;

import 'dart:async';
import 'dart:io';

import 'package:cadence/cadence.dart' hide RequestContext;
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_io/cadence_io.dart';
import 'package:dart_frog/dart_frog.dart';

import 'cadence_provider.dart';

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
final class CadenceHost<R, D> {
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

  var _open = 0;

  Completer<void>? _idle;

  /// The number of requests that the [provider] did not answer yet.
  int get openRequests => _open;

  /// Gives a middleware that counts the open requests of [inner].
  Middleware _counted(Middleware inner) => (handler) {
    final served = inner(handler);
    return (context) async {
      _open++;
      try {
        return await served(context);
      } finally {
        _open--;
        if (_open == 0) {
          _idle?.complete();
          _idle = null;
        }
      }
    };
  };

  /// Completes when no request is open.
  Future<void> _requestsDone() {
    if (_open == 0) return Future.value();
    return (_idle ??= Completer<void>()).future;
  }

  /// Builds the app one time, and gives the result. If the build fails or throws, writes the issues one time.
  ///
  /// This method does not throw.
  Future<Checked<App<R, D>>> app() => _app ??= () async {
    Checked<App<R, D>> built;
    try {
      built = await _build();
    } on Object catch (error, stackTrace) {
      built = Fail(Issues.single(Unexpected(error, stackTrace)));
    }
    // Refuse an authenticator that trusts a gateway. dart_frog has no gateway that verifies the claims.
    if (built case Pass(value: final app)) {
      if (refuseGatewayTrustOf(app, runtime: 'dart_frog') case Fail(:final issues)) {
        built = Fail<App<R, D>>(issues);
      }
    }
    if (built case Fail(:final issues)) {
      _errors.writeln('The cadence app did not build, so each request gets 503. Issues: ${issues.length}.');
      _writeIssues(issues);
    }
    return built;
  }();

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
    final runJobs = jobs && value.jobRegistry.jobs.isNotEmpty;
    // The `when` clause of the next statement reads this value.
    // ignore: move-variable-closer-to-its-usage
    final relayJob = runJobs && value.jobRegistry.jobs.any((job) => job.name == RelayJobOptions.name);
    if (relay case final options? when !relayJob) {
      switch (OutboxRelay.of(
        value,
        batch: options.batch,
        lease: options.lease,
        eagerGrace: options.eagerGrace,
        retry: options.retry,
      )) {
        case Fail(:final issues):
          _errors.writeln('The outbox relay did not start. Issues: ${issues.length}.');
          _writeIssues(issues);
          return Fail(issues);
        case Pass(value: final outbox):
          _relayWorker = RelayWorker<R, D>(outbox, idle: options.idle, wake: options.wake, onBatch: _writeBatch)
            ..start();
          _output.writeln('Outbox relay: batch ${outbox.batch}, idle ${options.idle.inMilliseconds} ms');
      }
    } else if (relay != null) {
      _output.writeln('Outbox relay: the job ${RelayJobOptions.name}');
    }
    if (runJobs) {
      final workers = _workers = JobWorkers<R, D>(
        JobRunner.of(value),
        onFail: (where, issues) {
          _errors.writeln('A job $where failed. Issues: ${issues.length}.');
          _writeIssues(issues);
        },
      )..start();
      _output.writeln(
        'Jobs: ${[for (final MapEntry(:key, :value) in workers.queues.entries) '${key.name} ($value)'].join(', ')}',
      );
    }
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
  Future<bool> stop({Duration timeout = const Duration(seconds: 10)}) async {
    final watch = Stopwatch()..start();
    Duration left() => timeout - watch.elapsed < .zero ? .zero : timeout - watch.elapsed;
    var finished = true;
    try {
      await _requestsDone().timeout(left());
    } on Object {
      finished = false;
    }
    try {
      await afterResponse.drain().timeout(left());
    } on Object {
      finished = false;
    }
    final stopped = await Future.wait([
      ?_workers?.stop(timeout: left()),
      ?_relayWorker?.stop(timeout: left()),
    ]);
    return finished && !stopped.contains(false);
  }

  /// Starts the host with [start], and serves [handler] with the `serve` of dart_frog on [ip] and [port].
  ///
  /// Use it as the `run` function of `main.dart`. If [stopOnSignals] is `true`, the process stops on `SIGINT` or
  /// `SIGTERM`: the server closes, the open work finishes in [shutdownTimeout] at most, and the process exits with
  /// the code `0`. Windows has no `SIGTERM`, so there only `SIGINT` (Ctrl+C) stops the server.
  Future<HttpServer> run(
    Handler handler,
    InternetAddress ip,
    int port, {
    bool stopOnSignals = true,
    Duration shutdownTimeout = const Duration(seconds: 10),
  }) async {
    await start();
    final server = await serve(handler, ip, port);
    _output.writeln('Client IP: $clientIp');
    if (stopOnSignals) {
      unawaited(
        _stopSignals().first.then((signal) async {
          _output.writeln(
            'Stopping on $signal: $openRequests open requests, ${afterResponse.pending} after-response works.',
          );
          // Close the server with no force first. It takes no new connection, and the open requests finish.
          final closing = server.close();
          if (!await stop(timeout: shutdownTimeout)) {
            _errors.writeln('The server stopped work that did not finish in $shutdownTimeout.');
          }
          await server.close(force: true);
          await closing.catchError((Object _) {});
          _output.writeln('Stopped.');
          exit(0);
        }),
      );
    }
    return server;
  }

  /// Writes a line for a batch with entries. Writes the issues of a failed claim or delivery.
  void _writeBatch(Checked<RelayReport> result) {
    switch (result) {
      case Fail(:final issues):
        _errors.writeln('The outbox relay did not claim a batch. Issues: ${issues.length}.');
        _writeIssues(issues);
      case Pass(value: final report) when report.claimed > 0:
        _output.writeln('Outbox relay: $report');
        for (final MapEntry(key: id, value: issues) in report.failures.entries) {
          _errors.writeln('The outbox relay did not deliver $id. Issues: ${issues.length}.');
          _writeIssues(issues);
        }
      case Pass():
        break;
    }
  }

  void _writeIssues(Issues issues) {
    for (final issue in issues) {
      _errors.writeln(
        '  - ${issue.describe()}',
      );
    }
  }
}

/// The signals that stop the server. Windows has no `SIGTERM` that a process can watch.
Stream<ProcessSignal> _stopSignals() {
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
