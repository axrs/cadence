part of 'trace_command.dart';

/// The options of `cadence explain` and `cadence trace`.
final class TraceOptions {
  /// Makes the options.
  const TraceOptions({
    required this.server,
    this.method,
    this.target,
    this.requestId,
    this.bodyFile,
    this.token,
    this.headers = const [],
    this.json = false,
    this.namespace = 'cadence',
  });

  /// Reads the options of [command] from [arguments], or gives `null` if they are not correct.
  ///
  /// - `explain <method> <target> [--body <file>] [--token <token>] [--header <name: value>]... [--url <url>] [--json]`
  /// - `trace <requestId> [--url <url>] [--json]`
  ///
  /// The default URL is `http://localhost:<port>`. The port is the variable `PORT`, or 8080. The [namespace] is the
  /// namespace of the app: the API of `cadence dev` is at `/_<namespace>/api`.
  static TraceOptions? tryParse(
    String command,
    List<String> arguments, {
    Map<String, String>? environment,
    String namespace = 'cadence',
  }) {
    final reader = _TraceReader(command);
    if (!reader.read(arguments)) return null;
    final server = _serverOf(environment ?? Platform.environment, reader.values['--url']);
    if (server == null) return null;
    return _commandOf(reader, server: server, namespace: namespace);
  }

  /// Gives the URL of `cadence dev`: the [url], or `http://localhost:<port>` with the `PORT` of the [environment].
  ///
  /// A `PORT` that is not a number uses 8080, as `cadence dev` and the server do. If the URL has no scheme, gives
  /// `null`.
  static Uri? _serverOf(Map<String, String> environment, String? url) {
    final port = int.tryParse(environment['PORT'] ?? '') ?? 8080;
    final server = Uri.tryParse(url ?? 'http://localhost:$port');
    return server == null || !server.hasScheme ? null : server;
  }

  /// Makes the options of the command of the [reader]. Gives `null` if the positional arguments are not correct.
  static TraceOptions? _commandOf(_TraceReader reader, {required Uri server, required String namespace}) {
    final json = reader.values.containsKey('--json');
    return switch ((reader.command, reader.positional)) {
      ('explain', [final method, final target]) => TraceOptions(
        server: server,
        method: method.toUpperCase(),
        target: target,
        bodyFile: reader.values['--body'],
        token: reader.values['--token'],
        headers: reader.headers,
        json: json,
        namespace: namespace,
      ),
      ('trace', [final requestId]) => TraceOptions(
        server: server,
        requestId: requestId,
        json: json,
        namespace: namespace,
      ),
      _ => null,
    };
  }

  /// The base URL of `cadence dev`.
  final Uri server;

  /// The method of the request of `explain`.
  final String? method;

  /// The path and the query of the request of `explain`.
  final String? target;

  /// The id of the request of `trace`.
  final String? requestId;

  /// The file of the body of the request of `explain`.
  final String? bodyFile;

  /// The bearer token of the request of `explain`.
  final String? token;

  /// The other headers of the request of `explain`.
  final List<(String, String)> headers;

  /// Whether the command writes the trace as JSON, not as text.
  final bool json;

  /// The namespace of the app. The API of `cadence dev` is at `/_<namespace>/api`.
  final String namespace;

  Uri _api(String path) => server.resolve('/_$namespace/api/$path');
}

/// Reads the arguments of the [command] `explain` or `trace`: the positional arguments, the options and the headers.
final class _TraceReader {
  _TraceReader(this.command);

  /// `explain` or `trace`.
  final String command;

  /// The arguments that are not options.
  final positional = <String>[];

  /// The value of each option. The flag `--json` has the value `''`.
  final values = <String, String>{};

  /// The headers of the options `--header`.
  final headers = <(String, String)>[];

  /// Reads the [arguments]. Gives `false` if they are not correct.
  bool read(List<String> arguments) {
    var i = 0;
    while (i < arguments.length) {
      final used = _take(arguments[i], arguments.elementAtOrNull(i + 1));
      if (used == null) return false;
      i += used;
    }
    return true;
  }

  /// Reads the [argument], with the [next] argument as its value if the option needs it.
  ///
  /// Gives the number of arguments that it read. If the argument is not correct, gives `null`.
  int? _take(String argument, String? next) {
    if (argument == '--json') {
      values[argument] = '';
      return 1;
    }
    if (!argument.startsWith('-')) {
      positional.add(argument);
      return 1;
    }
    if (!_takes(argument) || values.containsKey(argument) || next == null) return null;
    if (argument != '--header') {
      values[argument] = next;
      return 2;
    }
    final header = _header(next);
    if (header == null) return null;
    headers.add(header);
    return 2;
  }

  /// Gives whether the command takes the [option]. Only `explain` takes `--body`, `--token` and `--header`.
  bool _takes(String option) =>
      option == '--url' || (command == 'explain' && const {'--body', '--token', '--header'}.contains(option));

  /// Gives the name and the value of the [header] `<name: value>`, or `null` if it has no name.
  static (String, String)? _header(String header) {
    final colon = header.indexOf(':');
    if (colon < 1) return null;
    return (header.substring(0, colon).trim(), header.substring(colon + 1).trim());
  }
}
