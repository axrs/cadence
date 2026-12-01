/// The commands `cadence explain` and `cadence trace`. They use the explorer of `cadence dev`.
library;

import 'dart:convert';
import 'dart:io';

import 'package:cadence_contract/cadence_contract.dart';

import 'exit_codes.dart';

/// Sends a request to the explorer of `cadence dev`, and gives the status and the text of the response.
///
/// If [body] is `null`, the request is `GET`. Else it is `POST` with the JSON [body]. A failure gives `Fail` with
/// `Unavailable`. The function does not throw.
typedef DevApi = Future<Checked<(int, String)>> Function(Uri url, {String? body});

/// A [DevApi] with the `HttpClient` of `dart:io`.
Future<Checked<(int, String)>> httpDevApi(Uri url, {String? body}) async {
  final client = HttpClient();
  try {
    final request = body == null ? await client.getUrl(url) : await client.postUrl(url);
    request.headers.set('accept', 'application/json');
    if (body != null) {
      request.headers.contentType = .json;
      request.write(body);
    }
    final response = await request.close();
    return Pass((response.statusCode, await utf8.decodeStream(response)));
  } on Object catch (error) {
    return Fail(Issues.of(Issue(const Unavailable(), hint: Because('The request to cadence dev failed ($error).'))));
  } finally {
    client.close(force: true);
  }
}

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
  static TraceOptions? parse(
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

/// Runs `cadence explain`, and gives the exit code.
///
/// The command sends the request to `POST /_<namespace>/api/explain` of `cadence dev`. Thus the dry run uses the app
/// and the dev root of the dev server. The command writes the trace of the dry run to [out].
///
/// The exit code is:
///
/// - [exitOk] if the request gets to the handler.
/// - [exitProblem] if a step stops the request, if the body file cannot be read, or if the dev server does not
///   answer.
///
/// This method does not throw.
Future<int> explain(
  TraceOptions options, {
  required StringSink out,
  required StringSink err,
  DevApi api = httpDevApi,
}) async {
  final (:read, :body) = await _bodyOf(err, options.bodyFile);
  if (!read) return exitProblem;
  final data = await _call(api, err, options._api('explain'), body: _explainRequest(options, body));
  if (data == null) return exitProblem;
  final trace = data['trace'];
  if (trace is! Map<String, Object?>) {
    err.writeln('cadence explain: the dev server gave no trace.');
    return exitProblem;
  }
  final reached = trace['terminalNode'] == 'handle' && data['status'] == 204;
  out.write(options.json ? '${const JsonEncoder.withIndent('  ').convert(data)}\n' : _explainText(trace, reached));
  return reached ? exitOk : exitProblem;
}

/// Reads the body file at [path], if there is one.
///
/// If the file cannot be read, writes the reason to [err], and the result has `read: false`.
Future<({bool read, String? body})> _bodyOf(StringSink err, String? path) async {
  if (path == null) return (read: true, body: null);
  try {
    return (read: true, body: await File(path).readAsString());
  } on Object catch (error) {
    err.writeln('cadence explain: the body file $path cannot be read: $error');
    return (read: false, body: null);
  }
}

/// Gives the JSON of the request of `explain`: the method, the target, the headers and the [body].
///
/// The token gives `authorization`, and a body gives `content-type`, if the headers of the [options] do not.
String _explainRequest(TraceOptions options, String? body) {
  final names = {for (final (name, _) in options.headers) name.toLowerCase()};
  final headers = [
    for (final (name, value) in options.headers) {'name': name, 'value': value},
    if (options.token case final token? when !names.contains('authorization'))
      {'name': 'authorization', 'value': 'Bearer $token'},
    if (body != null && !names.contains('content-type')) {'name': 'content-type', 'value': 'application/json'},
  ];
  return jsonEncode({'method': options.method, 'target': options.target, 'headers': headers, 'body': ?body});
}

/// Gives the text of `explain`: whether the request gets to the handler, then the [trace].
String _explainText(Map<String, Object?> trace, bool reached) {
  final summary = reached
      ? 'The request gets to the handler. The dry run did not call the handler, and the work rolled back.'
      : 'A step stops the request before the handler.';
  return '$summary\n\n${traceText(trace)}';
}

/// Runs `cadence trace`, and gives the exit code.
///
/// The command reads the trace of the request from `GET /_<namespace>/api/traces/<requestId>` of `cadence dev`, and
/// writes it to [out]. The dev server keeps the traces of its last requests.
///
/// The exit code is [exitOk] if the dev server has the trace. Else it is [exitProblem]. This method does not throw.
Future<int> trace(
  TraceOptions options, {
  required StringSink out,
  required StringSink err,
  DevApi api = httpDevApi,
}) async {
  final requestId = options.requestId!;
  final data = await _call(api, err, options._api('traces/${Uri.encodeComponent(requestId)}'), missing: requestId);
  if (data == null) return exitProblem;
  out.write(options.json ? '${const JsonEncoder.withIndent('  ').convert(data)}\n' : traceText(data));
  return exitOk;
}

/// Calls the [api], and gives the JSON object of the response. If the call fails, writes the reason to [err] and
/// gives `null`.
Future<Map<String, Object?>?> _call(
  DevApi api,
  StringSink err,
  Uri url, {
  String? body,
  String? missing,
}) async {
  switch (await api(url, body: body)) {
    case Fail(:final issues):
      final reason = issues.first.hint is Because ? (issues.first.hint! as Because).reason : issues.first.code;
      err.writeln('cadence: the dev server at ${url.origin} did not answer. Start it with cadence dev. $reason');
      return null;
    case Pass(value: (404, _)) when missing != null:
      err.writeln('cadence trace: the dev server has no trace of the request $missing.');
      return null;
    case Pass(:final value):
      return _objectOf(err, url, value);
  }
}

/// Gives the JSON object of the [response] of the [url]: its status and its text.
///
/// If the status is not 200, or the text is not a JSON object, writes the reason to [err] and gives `null`.
Map<String, Object?>? _objectOf(StringSink err, Uri url, (int, String) response) {
  final (status, text) = response;
  final Object? decoded;
  try {
    decoded = jsonDecode(text);
  } on FormatException {
    err.writeln('cadence: ${url.path} gave $status, and the response is not JSON.');
    return null;
  }
  if (status == 200 && decoded is Map<String, Object?>) return decoded;
  err.writeln('cadence: ${url.path} gave $status: $text');
  return null;
}

/// Gives the [trace] as text: a summary, then the path, the issues and the settlement.
///
/// The [trace] is `StoredTrace.data`.
String traceText(Map<String, Object?> trace) {
  final steps = [
    for (final step in trace['steps'] as List<Object?>? ?? const []) ?step as Map<String, Object?>?,
  ];
  return terminalText(
    [
      _summaryLine(trace),
      '',
      'Path:',
      ..._pathLines(steps, trace['terminalNode']),
      '',
      'Issues:',
      ..._orNone(_issueLines(steps)),
      '',
      'Settlement:',
      ..._orNone([for (final step in steps) ?_settlementOf(step)]),
      '',
    ].join('\n'),
  );
}

/// Gives the first line of the text of the [trace]: the status, the terminal node, the endpoint, the duration and
/// the request id.
String _summaryLine(Map<String, Object?> trace) {
  final duration = trace['duration'];
  return [
    '${trace['status'] ?? '-'} at ${trace['terminalNode'] ?? '-'}',
    trace['endpoint'] ?? 'no route',
    if (duration is num) _millis(duration),
    'request ${trace['requestId'] ?? '-'}',
  ].join(' · ');
}

/// Gives a line for each node of the [steps]: the phase, the node and the answer. The [terminal] node has a mark.
List<String> _pathLines(List<Map<String, Object?>> steps, Object? terminal) => [
  for (final step in steps)
    if (step['type'] == 'node')
      '  ${'${step['phase'] ?? '-'}'.padRight(12)} ${'${step['node'] ?? '-'}'.padRight(28)} '
          '${step['answer'] ?? '-'}${step['node'] == terminal ? ' <' : ''}',
];

/// Gives a line for each issue of the [steps]: the code, the pointer, the message and the step.
List<String> _issueLines(List<Map<String, Object?>> steps) => [
  for (final step in steps)
    for (final issue in step['issues'] as List<Object?>? ?? const [])
      if (issue is Map<String, Object?>) _issueLine(step, issue),
];

/// Gives the line of the [issue] of the [step].
String _issueLine(Map<String, Object?> step, Map<String, Object?> issue) {
  final pointer = issue['pointer'];
  final message = issue['message'];
  return [
    '  ${issue['code'] ?? 'unknown'}',
    if (pointer is String && pointer.isNotEmpty) ' at $pointer',
    if (message != null) ': $message',
    ' (${step['node'] ?? step['type'] ?? '-'})',
  ].join();
}

/// Gives the line of the settlement of the [step], or `null` if the step is not a part of the settlement.
String? _settlementOf(Map<String, Object?> step) => switch (step['type']) {
  'work' => '  work ${step['kind'] ?? '-'}${step['workId'] == null ? '' : ' ${step['workId'] ?? ''}'}',
  'interceptor' => '  interceptor ${step['name'] ?? '-'}${step['calledNext'] == false ? ' (stopped the request)' : ''}',
  'safety_net' => '  safety net ${step['errorType'] ?? '-'}',
  'outbound' =>
    '  outbound ${step['service'] ?? '-'} ${step['method'] ?? '-'} ${step['route'] ?? '-'} '
        '${step['status'] ?? 'no status'} ${_millis(step['took'])}',
  'note' => '  note ${step['key'] ?? '-'} = ${jsonEncode(step['value'])}',
  _ => null,
};

/// Gives the [lines], or the line `none` if there are no lines.
List<String> _orNone(List<String> lines) => lines.isEmpty ? const ['  none'] : lines;

/// Gives the [text] with each C0 and C1 control character, except a line feed, as a `\u{..}` escape.
///
/// A trace has data from the client, for example the key of an unknown field. A control character in it can
/// operate the terminal, for example to change the clipboard. Thus write data from a server through this function.
String terminalText(String text) => text.replaceAllMapped(
  RegExp('[\x00-\x09\x0B-\x1F\x7F-\x9F]'),
  (match) => '\\u{${match[0]!.codeUnitAt(0).toRadixString(16)}}',
);

/// Gives the [micros] as milliseconds, for example `12.5 ms`, or `-` if [micros] is not a number.
String _millis(Object? micros) => micros is num ? '${(micros / 1000).toStringAsFixed(1)} ms' : '-';
