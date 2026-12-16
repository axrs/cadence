part of 'app_runner.dart';

/// The text of [devRunnerSource]. The function puts the value of each placeholder `{{name}}` in it.
const _devRunnerText = '''
// The `cadence` command wrote this file. Do not change it. The command writes it again for each run.
import 'dart:async';
import 'dart:convert';
import 'dart:developer';
import 'dart:io';

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_shelf/cadence_shelf.dart';
import 'package:shelf/shelf.dart' as shelf;
import '{{appLibrary}}' as app_library;
import '{{devLibrary}}' as root_library;
{{authKitImport}}{{authImport}}
{{clockSpeed}}
{{issuer}}
// The static types of the functions give the type arguments R and D.
Future<void> main() => _serve(app_library.{{appName}}{{authArgument}});

Future<void> _serve<R, D>(
  FutureOr<Checked<App<R, D>>> Function(R root, {required Authenticator<D> auth, required SecurityPolicy security}) build, {
  Authenticator<D> Function(R root)? auth,
}) async {
  final App<R, D> app;
  switch (await _build(build, auth)) {
    case Fail(:final issues):
      _writeIssues(issues);
      exit(78);
    case Pass(:final value):
      app = value;
  }
  _recordNamespace(app.namespace);
  stdout
    ..writeln(app.describe())
    ..writeln();
  if (auth == null) {
    stdout
      ..writeln('cadence.yaml has no auth.dev, so each caller is anonymous. A route that requires authentication gives 401.')
      ..writeln();
  }
  if (build is! _BuildWithLogs<R, D>) {
    stdout
      ..writeln('The logs of the app are in its own format. For text logs, give {{appName}} the argument LogPolicy? logs.')
      ..writeln();
  }
  final queue = AfterResponseQueue();
  var handler = _handlerOf(app, queue);
  var sockets = ServedSockets.of(app, source: 'dev');
  var workers = _work(app);
  var relay = _relay(app);
  var unreadWait = app.unreadBodyWait;{{clockLine}}{{issuerLine}}
  final port = int.tryParse(Platform.environment['PORT'] ?? '') ?? 8080;
  final (server, connections) = await _open(Platform.environment['HOST'] ?? 'localhost', port);
  _port = server.port;
  // Give the open of a socket to the sockets of the app before shelf. Shelf cannot upgrade a connection. The open
  // of a socket does not go through the handler, so the explorer does not show its trace.
  server.listen(
    (request) => switch (sockets) {
      final served? when served.accepts(request) => served.serve(request, afterResponse: queue),
      _ => handleHttpRequest(
        (shelfRequest) => handler(shelfRequest),
        request,
        unreadWait: unreadWait,
        connections: connections,
      ),
    },
  );
  registerExtension('{{rebuildExtension}}', (method, parameters) async {
    switch (await _build(build, auth)) {
      case Fail(:final issues):
        _writeIssues(issues);
        return ServiceExtensionResponse.result(jsonEncode({'built': false}));
      case Pass(:final value):
        _recordNamespace(value.namespace);
        handler = _handlerOf(value, queue);
        unreadWait = value.unreadBodyWait;
        // Close the open sockets before you replace them. Each open socket uses the old app.
        await sockets?.close();
        sockets = ServedSockets.of(value, source: 'dev');
        await workers?.stop();
        workers = _work(value);
        await relay?.stop();
        relay = _relay(value);
        return ServiceExtensionResponse.result(jsonEncode({'built': true}));
    }
  });
  stdout
    ..writeln('Listening on http://\${_hostOf(server.address)}:\${server.port}')
    ..writeln('Explorer: http://localhost:\${server.port}/_\${app.namespace}');
  if (!server.address.isLoopback) {
    stdout.writeln(
      'Exposed (--expose): other machines can reach port \${server.port}: the routes of the app, its devOnly '
      'routes, and the internal causes of its problems. The explorer answers this machine only.',
    );
  }
}

/// Opens the server on the address of [host] and on [port], with the time limits of `serveShelf`. Gives the server
/// and its tracked socket. If the server does not open, writes why and exits with 1.
Future<(HttpServer, TrackedServerSocket)> _open(String host, int port) async {
  switch (await bindServer(host, port)) {
    case Fail(:final issues):
      stderr.writeln('The server did not open \$host:\$port: \${issues.map((issue) => issue.describe()).join(' ')}');
      exit(1);
    case Pass(value: final socket):
      final connections = TrackedServerSocket(socket);
      // The `SecurityPolicy` of the app gives the security headers, not `dart:io`.
      final server = HttpServer.listenOn(connections)..defaultResponseHeaders.clear();
      ServerTimeouts.standard.applyTo(server);
      return (server, connections);
  }
}

/// Gives the host of the URL of the server on [address]: `localhost` if this machine can use that name, else the
/// address.
String _hostOf(InternetAddress address) {
  final any = address == InternetAddress.anyIPv4 || address == InternetAddress.anyIPv6;
  return address.isLoopback || any ? 'localhost' : address.host;
}

/// Writes the [namespace] of the app to `{{namespaceRecordPath}}`, for `cadence trace` and `cadence explain`.
void _recordNamespace(String namespace) {
  try {
    File('{{namespaceRecordPath}}')
      ..createSync(recursive: true)
      ..writeAsStringSync(namespace);
  } on Object catch (_) {
    // The record is only a help.
  }
}

/// Starts the outbox relay of the [app], or gives `null` if the app has no outbox.
///
/// If the app has the built-in job of the relay, the workers of the jobs run it, and this function gives `null`.
RelayWorker<R, D>? _relay<R, D>(App<R, D> app) {
  if (app.outboxOf<D>() == null) return null;
  const options = RelayOptions();
  final made = relayWorkerOf(app, relay: options, jobs: true, out: stdout, err: stderr);
  final worker = made.valueOrNull;
  startRelayWorker(worker, relay: made is Pass ? options : null, out: stdout);
  return worker;
}

/// Starts the workers of the jobs of the [app], or gives `null` if the app has no jobs.
JobWorkers<R, D>? _work<R, D>(App<R, D> app) {
  final runner = _activity.observe(JobRunner.of(app, clock: _clock));
  if (!app.hasJobs) return null;
  final workers = JobWorkers<R, D>(
    runner,{{maxSleepLine}}
    onFail: (where, issues) {
      stderr.writeln('A job \$where failed. Issues: \${issues.length}.');
      for (final issue in issues) {
        stderr.writeln('  - \${issue.describe()}');
      }
    },
  )..start();
  stdout.writeln(
    'Jobs: \${[for (final MapEntry(:key, :value) in workers.queues.entries) '\${key.name} (\$value)'].join(', ')}',
  );
  return workers;
}

Future<Checked<App<R, D>>> _build<R, D>(
  FutureOr<Checked<App<R, D>>> Function(R root, {required Authenticator<D> auth, required SecurityPolicy security}) build,
  Authenticator<D> Function(R root)? auth,
) async {
  try {
    final Object? made = await {{makeRoot}};
    var root = made;
    if (made is Checked<Object?>) {
      switch (made) {
        case Fail(:final issues):
          return Fail(issues);
        case Pass(:final value):
          root = value;
      }
    }
    if (root is! R) {
      stderr.writeln('{{dev}} gave \${root.runtimeType}, not the root of {{app}}.');
      return Fail(Issues.single(Unexpected(root.runtimeType, StackTrace.current)));
    }
    const security = SecurityPolicy.relaxed(environment: Environment.local);
    final authenticator = auth?.call(root) ?? _Anonymous<D>();
    // The app function can be async, for example to load the messages of the languages.
    if (build is _BuildWithLogs<R, D>) return await build(root, auth: authenticator, security: security, logs: _devLogs);
    return await build(root, auth: authenticator, security: security);
  } on Object catch (error, stackTrace) {
    stderr.writeln('cadence dev could not build the app with {{app}} and {{dev}}: \$error');
    return Fail(Issues.single(Unexpected(error, stackTrace)));
  }
}

/// An app function that also takes the log policy of `cadence dev`. It can be async.
typedef _BuildWithLogs<R, D> =
    FutureOr<Checked<App<R, D>>> Function(
      R root, {
      required Authenticator<D> auth,
      required SecurityPolicy security,
      LogPolicy? logs,
    });

/// The log policy of `cadence dev`: the text format on the standard output, from the level `debug`.
final _devLogs = LogPolicy(outputs: [LogOutputs.stdout(format: LogFormat.text, minLevel: LogLevel.debug)]);

/// The traces of the last requests, for the explorer at `/_<namespace>`.
final _traces = RingBufferTraceStore();

/// What the workers did with the jobs and the outbox, for the explorer.
final _activity = DevActivity(clock: _clock);

/// The port of the server, for the links to the explorer.
var _port = 0;

/// The files of the explorer, with their content types, by their path after `/_<namespace>`. The paths in the files
/// are at `/_cadence`. `_explore` changes them to the namespace of the app.
final _assets = <String, (String, String)>{
  '': ('text/html; charset=utf-8', utf8.decode(base64Decode('{{explorerHtml}}'))),
  '/explorer.js': ('text/javascript; charset=utf-8', utf8.decode(base64Decode('{{explorerScript}}'))),
  '/explorer.css': ('text/css; charset=utf-8', utf8.decode(base64Decode('{{explorerStyle}}'))),
};

/// The paths of the views of the explorer after `/_<namespace>`. Each view is the same page.
const _pages = {'/routes', '/contracts', '/jobs', '/outbox', '/explain'};

/// Gives the shelf handler of the [app], with the explorer at `/_<namespace>`.
///
/// The handler keeps the trace of each request of the app, and writes a link to the trace of each response with a
/// status of 400 or more.
shelf.Handler _handlerOf<R, D>(App<R, D> app, AfterResponseQueue queue) {
  final explorer = _explorerOf(app);
  final base = '_\${app.namespace}';
  return (request) async {
    final path = request.url.path;
    if (path == base || path.startsWith('\$base/')) {
      return _explore(path.substring(base.length), request, explorer, app.namespace);
    }
    final handled = await app.handle(fromShelf(request));
    if (handled.afterResponse case final work?) queue.schedule(work);
    if (StoredTrace.of(handled.trace, redaction: app.observability.redaction) case Pass(:final value)) {
      await _traces.save(value);
    }
    final status = handled.response.status;
    if (status >= 400) {
      final link = 'http://localhost:\$_port/\$base/traces/\${Uri.encodeComponent(handled.trace.requestId)}';
      stdout.writeln('\${request.method} /\$path \$status: \$link');
    }
    return toShelfResponse(handled.response);
  };
}

/// Answers the [path] after `/_<namespace>`: a file of the explorer, or else a route of [explorer].
FutureOr<shelf.Response> _explore(String path, shelf.Request request, shelf.Handler explorer, String namespace) {
  final page = path.endsWith('/') ? path.substring(0, path.length - 1) : path;
  final asset = _assets[page] ?? (_pages.contains(page) || page.startsWith('/traces/') ? _assets[''] : null);
  if (asset == null) return explorer(request);
  final text = namespace == 'cadence' ? asset.\$2 : asset.\$2.replaceAll('/_cadence', '/_\$namespace');
  return shelf.Response.ok(
    text,
    headers: {
      'content-type': asset.\$1,
      'content-security-policy': SecureHeaders.htmlPolicy,
      'cache-control': 'no-store',
    },
  );
}

/// Builds the app of the dev routes of the [app]. If it does not build, each request of the explorer gets 500.
shelf.Handler _explorerOf<R, D>(App<R, D> app) {
  final built = App.build<Object?, Object?>(
    routes: devToolRoutes<Object?>(
      app.routes,
      traces: _traces,
      activity: _activity,
      explain: app.explain,
      redaction: app.observability.redaction,
      namespace: app.namespace,
    ),
    root: null,
    work: const UnitOfWork.none(reason: 'The explorer reads the records of the dev server only.'),
    security: const SecurityPolicy.strict(environment: Environment.local),
    observability: Observability(logs: LogPolicy.json(write: (_) {})),
  );
  switch (built) {
    case Pass(:final value):
      return toShelf(value);
    case Fail(:final issues):
      _writeIssues(issues);
      return (_) => shelf.Response.internalServerError(body: 'The explorer did not build.');
  }
}

void _writeIssues(Issues issues) {
  stderr.writeln('The app did not build. Issues: \${issues.length}.');
  for (final issue in issues) {
    stderr.writeln('  - \${issue.describe()}');
  }
}

/// The authenticator of an app with no `auth.dev`. It makes each caller [Anonymous], so a route that requires
/// authentication gives 401.
///
/// Do not use `NoAuthenticator` here. `App.build` refuses a route that requires authentication with it.
final class _Anonymous<D> implements Authenticator<D> {
  const _Anonymous();

  @override
  Future<AuthOutcome> authenticate(RawRequest request, D deps) async => const Anonymous();
}
{{speedClock}}''';
