/// The start and the graceful stop of a cadence app on relic.
library;

import 'dart:async';
import 'dart:io';

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_io/cadence_io.dart';
import 'package:relic/relic.dart' as relic;

import 'to_relic.dart';

/// The exit code of [serveRelic] when the app does not build: `EX_CONFIG`.
const _exitConfig = 78;

/// A cadence app that relic serves. [startRelic] makes it.
final class RelicCadenceServer {
  RelicCadenceServer._(
    this._relicApp,
    this.url,
    this.afterResponse, {
    relic.RelicApp? adminApp,
    this.adminUrl,
    this.jobs,
    this.relay,
    List<TrackedServerSocket> sockets = const [],
  }) : _adminApp = adminApp,
       _sockets = sockets;

  final List<TrackedServerSocket> _sockets;

  /// Closes the sockets of the servers. `HttpServer.close` does not close a socket that `HttpServer.listenOn` got.
  Future<void> _closeSockets() async {
    for (final socket in _sockets) {
      try {
        await socket.close();
      } on Object {
        // The socket is already closed.
      }
    }
  }

  final relic.RelicApp _relicApp;

  final relic.RelicApp? _adminApp;

  final Set<Future<void>> _open = {};

  /// The address of the server, for example `http://127.0.0.1:8080`.
  final Uri url;

  /// The port of the server, for example `8080`. If the server got port 0, this is the port that it opened.
  int get port => url.port;

  /// The address of the admin server, for example `http://127.0.0.1:8081`, or `null` if there is no admin server.
  final Uri? adminUrl;

  /// The queue of the after-response work of the requests.
  final AfterResponseQueue afterResponse;

  /// The workers and the scheduler of the jobs, or `null` if the server does not run the jobs.
  final JobWorkers<Object?, Object?>? jobs;

  /// The outbox relay, or `null` if the server does not run the relay.
  final RelayWorker<Object?, Object?>? relay;

  /// The number of requests that started and did not get their response.
  int get openRequests => _open.length;

  /// Stops the server, the [jobs] and the [relay] at once. Open requests and after-response work do not finish.
  ///
  /// An outbox entry that the relay did not deliver keeps its lease. A relay claims it again after the lease.
  Future<void> close() async {
    await jobs?.stop(timeout: .zero);
    await relay?.stop(timeout: .zero);
    await _relicApp.close(force: true);
    await _adminApp?.close(force: true);
    await _closeSockets();
  }

  /// Stops the server, and lets the open work finish:
  ///
  /// 1. The server stops to accept connections.
  /// 2. The open requests get their responses.
  /// 3. The after-response work of the requests finishes.
  /// 4. The [jobs] and the [relay] stop, and the attempts and the batch that started finish.
  ///
  /// The steps share the [timeout]. If the work does not finish in the time, the server stops it and the result is
  /// `false`. Else the result is `true`. This method does not throw.
  Future<bool> stop({Duration timeout = const Duration(seconds: 10)}) async {
    final watch = Stopwatch()..start();
    Duration left() => timeout - watch.elapsed < .zero ? .zero : timeout - watch.elapsed;
    var finished = true;
    try {
      await Future.wait([
        _relicApp.close(grace: left()),
        ?_adminApp?.close(grace: left()),
        _closeSockets(),
      ]);
    } on Object {
      finished = false;
    }
    if (_open.isNotEmpty) finished = false;
    try {
      await afterResponse.drain().timeout(left());
    } on Object {
      finished = false;
    }
    final stopped = await Future.wait([
      ?jobs?.stop(timeout: left()),
      ?relay?.stop(timeout: left()),
    ]);
    if (stopped.contains(false)) finished = false;
    return finished;
  }

  /// Counts [handler] in [openRequests] while it runs.
  relic.Handler _counted(relic.Handler handler) => (request) {
    final answer = Future.sync(() => handler(request));
    final done = answer.then<void>((_) {}, onError: (Object _) {});
    _open.add(done);
    unawaited(done.whenComplete(() => _open.remove(done)));
    return answer;
  };

  @override
  String toString() => 'RelicCadenceServer($url)';
}

/// Builds the app with [build] and serves it with relic on [host] and [port].
///
/// The function writes the route listing of the app and the address of the server to [out] (the default is the
/// standard output). If the build fails or throws, it writes each issue to [err] (the default is the standard
/// error), opens no port, and gives the `Fail`. If the port does not open, it gives a `Fail` with `Unavailable`.
///
/// The [host] is `localhost`, an `InternetAddress`, or a name or an address as text. Give the port `0` to use a
/// free port.
///
/// The [clientIp] strategy decides the address of the client and whether the client used HTTPS. The default trusts
/// no header. Behind a load balancer, use `ClientIp.fromForwarded(trustedHops: 1)`.
///
/// If [jobs] is `true`, the server also runs the jobs of the app with `JobWorkers`, and [out] gets a line with the
/// queues. The workers write the issues of each failure to [err].
///
/// If you give [relay], the server also runs an `OutboxRelay` with these options. If the app has no outbox, the
/// result is a `Fail`, and the port does not open. If [jobs] is `true` and the app has the built-in job
/// `cadence.outbox_relay`, that job delivers the entries, and the server does not run a second relay.
///
/// If you give [adminPort], the server also listens on that port on the same [host]. The admin port serves only the
/// paths that start with [adminPrefix]. The main port gives `404` for these paths, also after a path version such as
/// `/v1/_admin`. If the admin port does not open,
/// the result is a `Fail` with `Unavailable`. This function does not throw.
///
/// The [timeouts] set the idle time of a kept-alive connection. The default is 60 seconds.
Future<Checked<RelicCadenceServer>> startRelic<R, D>(
  Future<Checked<App<R, D>>> Function() build, {
  Object host = 'localhost',
  int port = 8080,
  ClientIp clientIp = const ClientIp.socket(),
  bool jobs = false,
  RelayOptions? relay,
  int? adminPort,
  String adminPrefix = '/_admin',
  ServerTimeouts timeouts = .standard,
  StringSink? out,
  StringSink? err,
}) async {
  final output = out ?? stdout;
  final errors = err ?? stderr;
  Checked<App<R, D>> built;
  try {
    built = await build();
  } on Object catch (error, stackTrace) {
    built = Fail(Issues.single(Unexpected(error, stackTrace)));
  }
  // Refuse an authenticator that trusts a gateway. relic has no gateway that verifies the claims.
  if (built case Pass(value: final app)) {
    if (refuseGatewayTrustOf(app, runtime: 'relic') case Fail(:final issues)) {
      built = Fail<App<R, D>>(issues);
    }
  }
  final App<R, D> app;
  switch (built) {
    case Fail(:final issues):
      errors.writeln('The app did not build. Issues: ${issues.length}.');
      for (final issue in issues) {
        errors.writeln(_line(issue));
      }
      return Fail(issues);
    case Pass(:final value):
      app = value;
  }
  final runJobs = jobs && app.jobRegistry.jobs.isNotEmpty;
  final relayJob = runJobs && app.jobRegistry.jobs.any((job) => job.name == RelayJobOptions.name);
  RelayWorker<R, D>? relayWorker;
  if (relay != null && !relayJob) {
    switch (OutboxRelay.of(
      app,
      batch: relay.batch,
      lease: relay.lease,
      eagerGrace: relay.eagerGrace,
      retry: relay.retry,
    )) {
      case Fail(:final issues):
        errors.writeln('The outbox relay did not start. Issues: ${issues.length}.');
        for (final issue in issues) {
          errors.writeln(_line(issue));
        }
        return Fail(issues);
      case Pass(:final value):
        relayWorker = RelayWorker<R, D>(
          value,
          idle: relay.idle,
          wake: relay.wake,
          onBatch: (result) => _writeBatch(result, output, errors),
        );
    }
  }
  output
    ..writeln(app.describe())
    ..writeln();
  final queue = AfterResponseQueue();
  final relicApp = relic.RelicApp();
  final InternetAddress address;
  final relic.RelicServer server;
  final TrackedServerSocket connections;
  try {
    // A name that does not resolve gives a `Fail`, as a port that does not open.
    address = await _addressOf(host);
    // Listen on a tracked socket. Then the server can close the connection of a client that does not read.
    connections = TrackedServerSocket(await ServerSocket.bind(address, port));
    server = await relicApp.run(() => relic.IOAdapter(HttpServer.listenOn(connections)..idleTimeout = timeouts.idle));
  } on Object catch (error) {
    errors.writeln('The server did not open $host:$port: $error');
    return Fail(Issues.single(const Unavailable()));
  }
  relic.RelicApp? adminApp;
  relic.RelicServer? adminServer;
  TrackedServerSocket? adminConnections;
  if (adminPort != null) {
    adminApp = relic.RelicApp();
    try {
      final admin = adminConnections = TrackedServerSocket(await ServerSocket.bind(address, adminPort));
      adminServer = await adminApp.run(() => relic.IOAdapter(HttpServer.listenOn(admin)..idleTimeout = timeouts.idle));
    } on Object catch (error) {
      await relicApp.close(force: true);
      await connections.close();
      errors.writeln('The admin server did not open $host:$adminPort: $error');
      return Fail(Issues.single(const Unavailable()));
    }
  }
  final workers = runJobs
      ? JobWorkers<R, D>(
          JobRunner.of(app),
          onFail: (where, issues) {
            errors.writeln('A job $where failed. Issues: ${issues.length}.');
            for (final issue in issues) {
              errors.writeln(_line(issue));
            }
          },
        )
      : null;
  final name = host is InternetAddress ? host.address : '$host';
  final url = Uri(scheme: 'http', host: name, port: server.port);
  final running = RelicCadenceServer._(
    relicApp,
    url,
    queue,
    adminApp: adminApp,
    adminUrl: adminServer == null ? null : Uri(scheme: 'http', host: name, port: adminServer.port),
    jobs: workers,
    relay: relayWorker,
    sockets: [connections, ?adminConnections],
  );
  final handler = cadenceHandler(app, afterResponse: queue, clientIp: clientIp, connections: connections);
  final adminHandler = cadenceHandler(app, afterResponse: queue, clientIp: clientIp, connections: adminConnections);
  bool isAdmin(relic.Request request) {
    // The engine removes a path version before it routes. Thus `/v1/_admin/info` is an admin path too.
    final path = app.versions.unversionedPath(request.url.path);
    return path == adminPrefix || path.startsWith('$adminPrefix/');
  }

  relicApp.fallback = running._counted(
    adminApp == null ? handler : (request) => isAdmin(request) ? relic.Response.notFound() : handler(request),
  );
  adminApp?.fallback = running._counted(
    (request) => isAdmin(request) ? adminHandler(request) : relic.Response.notFound(),
  );
  output.writeln('Client IP: $clientIp');
  if (workers != null) {
    workers.start();
    output.writeln(
      'Jobs: ${[for (final MapEntry(:key, :value) in workers.queues.entries) '${key.name} ($value)'].join(', ')}',
    );
  }
  if (relayWorker != null) {
    relayWorker.start();
    output.writeln('Outbox relay: batch ${relayWorker.relay.batch}, idle ${relay!.idle.inMilliseconds} ms');
  } else if (relay != null) {
    output.writeln('Outbox relay: the job ${RelayJobOptions.name}');
  }
  if (running.adminUrl case final adminUrl?) output.writeln('Admin routes on ${adminUrl.resolve(adminPrefix)}');
  output.writeln('Listening on $url');
  return Pass(running);
}

/// Serves the app of [build] with relic until the process gets `SIGINT` or `SIGTERM`.
///
/// ```dart
/// Future<void> main() => serveRelic(() async => buildShopApp(await localRoot()), port: 8080);
/// ```
///
/// The function starts the server with [startRelic], with the [clientIp], the [jobs], the [relay], the [adminPort]
/// and the [adminPrefix]. On a stop signal, it stops the server with `RelicCadenceServer.stop`, and lets the open
/// work finish for [shutdownTimeout] at most. Then the process exits. The [timeouts] set the idle time of a kept-alive connection. The default is 60 seconds.
///
/// The exit code is:
///
/// - `0` after a stop signal.
/// - `78` if the app does not build.
/// - `1` if the port does not open.
Future<void> serveRelic<R, D>(
  Future<Checked<App<R, D>>> Function() build, {
  Object host = 'localhost',
  int port = 8080,
  ClientIp clientIp = const ClientIp.socket(),
  bool jobs = false,
  RelayOptions? relay,
  int? adminPort,
  String adminPrefix = '/_admin',
  ServerTimeouts timeouts = .standard,
  Duration shutdownTimeout = const Duration(seconds: 10),
}) async {
  final RelicCadenceServer server;
  switch (await startRelic(
    build,
    host: host,
    port: port,
    clientIp: clientIp,
    jobs: jobs,
    relay: relay,
    adminPort: adminPort,
    adminPrefix: adminPrefix,
    timeouts: timeouts,
  )) {
    case Fail(:final issues) when issues.first.kind is Unavailable:
      exit(1);
    case Fail():
      exit(_exitConfig);
    case Pass(:final value):
      server = value;
  }
  final signal = await _stopSignals().first;
  stdout.writeln(
    'Stopping on $signal: ${server.openRequests} open requests, ${server.afterResponse.pending} after-response works.',
  );
  if (!await server.stop(timeout: shutdownTimeout)) {
    stderr.writeln('The server stopped work that did not finish in $shutdownTimeout.');
  }
  stdout.writeln('Stopped.');
  exit(0);
}

/// Gives the address of [host]. The text `localhost` is the IPv4 loopback address, as on shelf.
Future<InternetAddress> _addressOf(Object host) async => switch (host) {
  final InternetAddress address => address,
  'localhost' => InternetAddress.loopbackIPv4,
  final String text => InternetAddress.tryParse(text) ?? (await InternetAddress.lookup(text)).first,
  _ => throw ArgumentError.value(host, 'host', 'Give a String or an InternetAddress'),
};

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

String _line(Issue issue) => '  - ${issue.describe()}';

/// Writes a line to [out] for a batch with entries. Writes the issues of a failed claim or delivery to [err].
void _writeBatch(Checked<RelayReport> result, StringSink out, StringSink err) {
  switch (result) {
    case Fail(:final issues):
      err.writeln('The outbox relay did not claim a batch. Issues: ${issues.length}.');
      for (final issue in issues) {
        err.writeln(_line(issue));
      }
    case Pass(value: final report) when report.claimed > 0:
      out.writeln('Outbox relay: $report');
      for (final MapEntry(key: id, value: issues) in report.failures.entries) {
        err.writeln('The outbox relay did not deliver $id. Issues: ${issues.length}.');
        for (final issue in issues) {
          err.writeln(_line(issue));
        }
      }
    case Pass():
      break;
  }
}
