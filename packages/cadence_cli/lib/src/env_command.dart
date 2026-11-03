/// The commands `cadence trace --env` and `cadence explorer --env`. They read the trace store of a deployed
/// environment.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:cadence/cadence.dart';
import 'package:cadence_aws/cadence_aws.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_shelf/cadence_shelf.dart';

import 'cadence_config.dart';
import 'exit_codes.dart';
import 'explorer_assets.dart';
import 'trace_command.dart';

/// Gives the trace store of the environment [name] in the [config].
///
/// The environment has a `traces` setting: an S3 location, for example `s3://shop-traces/prod`, and a `region`. The
/// credentials come from the variables of the AWS SDKs in [environment] (see `AwsCredentials`), and the `region` of
/// the environment replaces `AWS_REGION`. If a setting or a variable is missing, gives a `Fail` with each issue.
Checked<TraceStore> environmentTraces(CadenceConfig config, String name, [Map<String, String>? environment]) {
  final at = IssuePath.root / 'environments' / name;
  final settings = config.environments[name];
  if (settings == null) {
    return Fail(
      Issues.single(
        const Required(),
        at: at,
        hint: Because('${CadenceConfig.fileName} has no environment $name. Add it under environments.'),
      ),
    );
  }
  final traces = Uri.tryParse(settings['traces'] ?? '');
  if (traces == null || traces.scheme != 's3' || traces.host.isEmpty) {
    return Fail(
      Issues.single(
        const Required(),
        at: at / 'traces',
        hint: const Because('The environment needs traces: an S3 location, for example s3://shop-traces/prod.'),
      ),
    );
  }
  final values = {...(environment ?? Platform.environment), 'AWS_REGION': ?settings['region']};
  return switch (S3Client.fromEnvironment(values)) {
    Pass(value: final client) => Pass(S3TraceStore(client: client, bucket: traces.host, prefix: _prefix(traces.path))),
    Fail(:final issues) => Fail(issues),
  };
}

/// Gives the key prefix of the [path] of an S3 location: no leading `/`, and a trailing `/` if it is not empty.
String _prefix(String path) {
  final trimmed = path.startsWith('/') ? path.substring(1) : path;
  return trimmed.isEmpty || trimmed.endsWith('/') ? trimmed : '$trimmed/';
}

/// Runs `cadence trace <requestId> --env <name>` on the [traces] of the environment [name], and gives the exit code.
///
/// The command writes the trace to [out], as text or as JSON if [json] is `true`. The exit code is [exitOk] if the
/// store has the trace. Else it is [exitProblem]. This method does not throw.
Future<int> traceFromEnvironment(
  TraceStore traces,
  String requestId, {
  required String name,
  required StringSink out,
  required StringSink err,
  bool json = false,
}) async {
  switch (await traces.find(requestId)) {
    case Fail(:final issues):
      err.writeln('cadence trace: the trace store of $name did not answer.');
      _writeReasons(issues, err);
      return exitProblem;
    case Pass(value: null):
      err.writeln('cadence trace: the trace store of $name has no trace of the request $requestId.');
      return exitProblem;
    case Pass(value: final StoredTrace found):
      out.write(json ? '${const JsonEncoder.withIndent('  ').convert(found.data)}\n' : traceText(found.data));
      return exitOk;
  }
}

/// Runs `cadence explorer --env <name>`: serves the explorer on `localhost` with the [traces] of the environment.
///
/// The explorer shows the requests and the traces of the store. It reads the store only. The port is [port], or a
/// free port if it is 0. The server runs until [stop] completes, or until you press Ctrl+C if [stop] is `null`.
/// The [listening] function gets the URL of the explorer. The explorer is at `/_<namespace>`.
///
/// The exit code is [exitOk] after the stop, or [exitProblem] if the port does not open. This method does not throw.
Future<int> explorerFromEnvironment(
  TraceStore traces, {
  required String name,
  required StringSink out,
  required StringSink err,
  int port = 8080,
  Future<void>? stop,
  void Function(Uri explorer)? listening,
  String namespace = 'cadence',
}) async {
  final built = App.build<Object?, Object?>(
    routes: devToolRoutes<Object?>(const [], traces: traces, namespace: namespace),
    root: null,
    work: const UnitOfWork.none(reason: 'The explorer reads the trace store of an environment only.'),
    security: const SecurityPolicy.strict(environment: .local),
    observability: Observability(logs: LogPolicy.json(write: (_) {})),
  );
  final App<Object?, Object?> app;
  switch (built) {
    case Fail(:final issues):
      err.writeln('cadence explorer: the explorer did not build.');
      _writeReasons(issues, err);
      return exitProblem;
    case Pass(:final value):
      app = value;
  }
  final HttpServer server;
  try {
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, port);
  } on Object catch (error) {
    err.writeln('cadence explorer: the server did not open localhost:$port: $error');
    return exitProblem;
  }
  final handler = toShelf(app);
  server.listen((request) {
    final asset = _asset(request.uri.path, namespace);
    if (asset == null) {
      unawaited(handleHttpRequest(request, handler));
      return;
    }
    request.response
      ..headers.set('content-type', asset.$1)
      ..headers.set('content-security-policy', SecureHeaders.htmlPolicy)
      ..headers.set('cache-control', 'no-store')
      ..write(asset.$2);
    unawaited(request.response.close());
  });
  final explorer = Uri.parse('http://localhost:${server.port}/_$namespace');
  out
    ..writeln('The explorer reads the traces of $name. It shows the requests and the traces only.')
    ..writeln('Explorer: $explorer');
  listening?.call(explorer);
  final signals = <StreamSubscription<ProcessSignal>>[];
  final stopped = Completer<void>();
  void finish() {
    if (!stopped.isCompleted) stopped.complete();
  }

  if (stop == null) {
    for (final signal in [ProcessSignal.sigint, if (!Platform.isWindows) ProcessSignal.sigterm]) {
      signals.add(signal.watch().listen((_) => finish()));
    }
  } else {
    unawaited(stop.then((_) => finish()));
  }
  await stopped.future;
  for (final signal in signals) {
    await signal.cancel();
  }
  await server.close(force: true);
  return exitOk;
}

/// Gives the content type and the text of the explorer file at [path], or `null` for an API route.
///
/// The explorer is at `/_<namespace>`.
(String, String)? _asset(String path, String namespace) {
  final page = path.endsWith('/') ? path.substring(0, path.length - 1) : path;
  final base = '/_$namespace';
  return switch (page) {
    _ when page == '$base/explorer.js' => (
      'text/javascript; charset=utf-8',
      explorerAssetIn(explorerScript, namespace),
    ),
    _ when page == '$base/explorer.css' => ('text/css; charset=utf-8', explorerStyle),
    _ when page.startsWith('$base/api/') => null,
    _ when page == base || page.startsWith('$base/') => (
      'text/html; charset=utf-8',
      explorerAssetIn(explorerHtml, namespace),
    ),
    _ => null,
  };
}

void _writeReasons(Issues issues, StringSink err) {
  for (final issue in issues) {
    err.writeln(
      [
        '  - ${issue.code}',
        if (issue.at.pointer.isNotEmpty) ' at ${issue.at.pointer}',
        if (issue.hint case Because(:final reason)) ': $reason',
      ].join(),
    );
  }
}

/// The options of `cadence trace --env` and `cadence explorer --env`.
final class EnvOptions {
  /// Makes the options.
  const EnvOptions({required this.environment, this.requestId, this.json = false, this.port = 8080});

  /// Reads the options of [command] from [arguments], or gives `null` if they are not correct.
  ///
  /// - `trace <requestId> --env <name> [--json]`
  /// - `explorer --env <name> [--port <port>]`
  ///
  /// The `--env` option is necessary. There is no default environment.
  static EnvOptions? parse(String command, List<String> arguments) {
    final positional = <String>[];
    String? environment;
    int? port;
    var json = false;
    for (var i = 0; i < arguments.length; i++) {
      final argument = arguments[i];
      // The check above keeps the index in the range of the list.
      // ignore: avoid-unsafe-collection-methods
      String? next() => i + 1 < arguments.length ? arguments[++i] : null;
      switch (argument) {
        case '--env' when environment == null:
          environment = next();
          if (environment == null || environment.isEmpty) return null;
        case '--json' when command == 'trace' && !json:
          json = true;
        case '--port' when command == 'explorer' && port == null:
          port = int.tryParse(next() ?? '');
          if (port == null || port < 0 || port > 65535) return null;
        case _ when argument.startsWith('-'):
          return null;
        default:
          positional.add(argument);
      }
    }
    if (environment == null) return null;
    return switch ((command, positional)) {
      ('trace', [final requestId]) => EnvOptions(environment: environment, requestId: requestId, json: json),
      ('explorer', []) => EnvOptions(environment: environment, port: port ?? 8080),
      _ => null,
    };
  }

  /// The name of the environment in `cadence.yaml`.
  final String environment;

  /// The id of the request of `trace`.
  final String? requestId;

  /// Whether `trace` writes the trace as JSON.
  final bool json;

  /// The port of `explorer` on `localhost`. 0 is a free port.
  final int port;
}
