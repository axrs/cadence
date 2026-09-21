/// The local server of an app: build, list the routes, and serve.
library;

import 'dart:io';

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';

import 'after_response_queue.dart';
import 'handle_http_request.dart';
import 'to_shelf.dart';

/// The exit code for an error in the configuration: `EX_CONFIG` of `sysexits.h`.
const exitConfig = 78;

/// A running server of an app.
final class ShelfServer {
  ShelfServer._(this.server, this.afterResponse);

  /// The `dart:io` server.
  final HttpServer server;

  /// The queue of the after-response work of the requests.
  final AfterResponseQueue afterResponse;

  /// The address of the server, for example `http://localhost:8080`.
  Uri get url => Uri(scheme: 'http', host: server.address.host, port: server.port);

  /// Stops the server at once, and does not wait for the requests that are open.
  Future<void> close() => server.close(force: true);

  @override
  String toString() => 'ShelfServer($url)';
}

/// Builds the app with [build], writes its route listing to [out], and serves it on [host] and [port].
///
/// If [build] gives a `Fail` or throws, writes each issue to [err], and gives a `Fail` with the issues. Then the
/// port does not open. If the port does not open, the result is a `Fail` with `Unavailable`. The default [out] is
/// the standard output, and the default [err] is the standard error. This function does not throw.
Future<Checked<ShelfServer>> startShelf<R, D>(
  Future<Checked<App<R, D>>> Function() build, {
  Object host = 'localhost',
  int port = 8080,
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
  final HttpServer server;
  try {
    server = await HttpServer.bind(host, port);
  } on Object catch (error) {
    errors.writeln('The server did not open $host:$port: $error');
    return Fail(Issues.single(const Unavailable()));
  }
  final queue = AfterResponseQueue();
  final handler = toShelf(app, afterResponse: queue);
  server.listen((request) => handleHttpRequest(request, handler));
  final running = ShelfServer._(server, queue);
  output.writeln('Listening on ${running.url}');
  return Pass(running);
}

/// Builds the app with [build], writes its route listing, and serves it on [host] and [port].
///
/// If the app does not build, writes each issue to the standard error, and stops the process with the exit code
/// 78 ([exitConfig]). The port does not open. If the port does not open, stops the process with the exit code 1.
Future<void> serveShelf<R, D>(
  Future<Checked<App<R, D>>> Function() build, {
  Object host = 'localhost',
  int port = 8080,
}) async {
  switch (await startShelf(build, host: host, port: port)) {
    case Fail(:final issues) when issues.first.kind is Unavailable:
      exit(1);
    case Fail():
      exit(exitConfig);
    case Pass():
      break;
  }
}

String _line(Issue issue) => [
  '  - ${issue.code}',
  ' at ${issue.at.pointer}',
  if (issue.hint case Because(:final reason)) ': $reason',
].join();
