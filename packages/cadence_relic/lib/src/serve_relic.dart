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
  RelicCadenceServer._(this._relicApp, this.url, this.afterResponse);

  final relic.RelicApp _relicApp;

  final Set<Future<void>> _open = {};

  /// The address of the server, for example `http://127.0.0.1:8080`.
  final Uri url;

  /// The queue of the after-response work of the requests.
  final AfterResponseQueue afterResponse;

  /// The number of requests that started and did not get their response.
  int get openRequests => _open.length;

  /// Stops the server at once. Open requests and after-response work do not finish.
  Future<void> close() => _relicApp.close(force: true);

  /// Stops the server, and lets the open work finish:
  ///
  /// 1. The server stops to accept connections.
  /// 2. The open requests get their responses.
  /// 3. The after-response work of the requests finishes.
  ///
  /// The steps share the [timeout]. If the work does not finish in the time, the server stops it and the result is
  /// `false`. Else the result is `true`. This method does not throw.
  Future<bool> stop({Duration timeout = const Duration(seconds: 10)}) async {
    final watch = Stopwatch()..start();
    Duration left() => timeout - watch.elapsed < Duration.zero ? Duration.zero : timeout - watch.elapsed;
    var finished = true;
    try {
      await _relicApp.close(grace: left());
    } on Object {
      finished = false;
    }
    if (_open.isNotEmpty) finished = false;
    try {
      await afterResponse.drain().timeout(left());
    } on Object {
      finished = false;
    }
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
/// no header. Behind a load balancer, use `ClientIp.fromForwarded(trustedHops: 1)`. This function does not throw.
Future<Checked<RelicCadenceServer>> startRelic<R, D>(
  Future<Checked<App<R, D>>> Function() build, {
  Object host = 'localhost',
  int port = 8080,
  ClientIp clientIp = const ClientIp.socket(),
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
  output
    ..writeln(app.describe())
    ..writeln();
  final queue = AfterResponseQueue();
  final relicApp = relic.RelicApp();
  final relic.RelicServer server;
  try {
    server = await relicApp.serve(address: await _addressOf(host), port: port);
  } on Object catch (error) {
    errors.writeln('The server did not open $host:$port: $error');
    return Fail(Issues.single(const Unavailable()));
  }
  final url = Uri(scheme: 'http', host: host is InternetAddress ? host.address : '$host', port: server.port);
  final running = RelicCadenceServer._(relicApp, url, queue);
  relicApp.fallback = running._counted(cadenceHandler(app, afterResponse: queue, clientIp: clientIp));
  output
    ..writeln('Client IP: $clientIp')
    ..writeln('Listening on $url');
  return Pass(running);
}

/// Serves the app of [build] with relic until the process gets `SIGINT` or `SIGTERM`.
///
/// ```dart
/// Future<void> main() => serveRelic(() async => buildShopApp(await localRoot()), port: 8080);
/// ```
///
/// The function starts the server with [startRelic]. On a stop signal, it stops the server with
/// `RelicCadenceServer.stop`, and lets the open work finish for [shutdownTimeout] at most. Then the process exits.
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
  Duration shutdownTimeout = const Duration(seconds: 10),
}) async {
  final RelicCadenceServer server;
  switch (await startRelic(build, host: host, port: port, clientIp: clientIp)) {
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

String _line(Issue issue) => [
  '  - ${issue.code}',
  ' at ${issue.at.pointer}',
  if (issue.hint case Because(:final reason)) ': $reason',
].join();
