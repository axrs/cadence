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
    final positional = <String>[];
    final headers = <(String, String)>[];
    String? url;
    String? bodyFile;
    String? token;
    var json = false;
    for (var i = 0; i < arguments.length; i++) {
      final argument = arguments[i];
      // The check above keeps the index in the range of the list.
      // ignore: avoid-unsafe-collection-methods
      String? next() => i + 1 < arguments.length ? arguments[++i] : null;
      switch (argument) {
        case '--json':
          json = true;
        case '--url' when url == null:
          url = next();
          if (url == null) return null;
        case '--body' when command == 'explain' && bodyFile == null:
          bodyFile = next();
          if (bodyFile == null) return null;
        case '--token' when command == 'explain' && token == null:
          token = next();
          if (token == null) return null;
        case '--header' when command == 'explain':
          final header = next();
          final colon = header?.indexOf(':') ?? -1;
          if (header == null || colon < 1) return null;
          headers.add((header.substring(0, colon).trim(), header.substring(colon + 1).trim()));
        case _ when argument.startsWith('-'):
          return null;
        default:
          positional.add(argument);
      }
    }
    // A `PORT` that is not a number uses 8080, as `cadence dev` and the server do.
    final port = int.tryParse((environment ?? Platform.environment)['PORT'] ?? '') ?? 8080;
    final server = Uri.tryParse(url ?? 'http://localhost:$port');
    if (server == null || !server.hasScheme) return null;
    return switch ((command, positional)) {
      ('explain', [final method, final target]) => TraceOptions(
        server: server,
        method: method.toUpperCase(),
        target: target,
        bodyFile: bodyFile,
        token: token,
        headers: headers,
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
  String? body;
  if (options.bodyFile case final path?) {
    try {
      body = await File(path).readAsString();
    } on Object catch (error) {
      err.writeln('cadence explain: the body file $path cannot be read: $error');
      return exitProblem;
    }
  }
  final names = {for (final (name, _) in options.headers) name.toLowerCase()};
  final headers = [
    for (final (name, value) in options.headers) {'name': name, 'value': value},
    if (options.token case final token? when !names.contains('authorization'))
      {'name': 'authorization', 'value': 'Bearer $token'},
    if (body != null && !names.contains('content-type')) {'name': 'content-type', 'value': 'application/json'},
  ];
  final request = jsonEncode({
    'method': options.method,
    'target': options.target,
    'headers': headers,
    'body': ?body,
  });
  final data = await _call(api, options._api('explain'), err, body: request);
  if (data == null) return exitProblem;
  final trace = data['trace'];
  if (trace is! Map<String, Object?>) {
    err.writeln('cadence explain: the dev server gave no trace.');
    return exitProblem;
  }
  final reached = trace['terminalNode'] == 'handle' && data['status'] == 204;
  if (options.json) {
    out.writeln(const JsonEncoder.withIndent('  ').convert(data));
  } else {
    out
      ..writeln(
        reached
            ? 'The request gets to the handler. The dry run did not call the handler, and the work rolled back.'
            : 'A step stops the request before the handler.',
      )
      ..writeln()
      ..write(traceText(trace));
  }
  return reached ? exitOk : exitProblem;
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
  final data = await _call(api, options._api('traces/${Uri.encodeComponent(requestId)}'), err, missing: requestId);
  if (data == null) return exitProblem;
  out.write(options.json ? '${const JsonEncoder.withIndent('  ').convert(data)}\n' : traceText(data));
  return exitOk;
}

/// Calls the [api], and gives the JSON object of the response. If the call fails, writes the reason to [err] and
/// gives `null`.
Future<Map<String, Object?>?> _call(
  DevApi api,
  Uri url,
  StringSink err, {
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
    case Pass(value: (final status, final text)):
      final Object? decoded;
      try {
        decoded = jsonDecode(text);
      } on FormatException {
        err.writeln('cadence: ${url.path} gave $status, and the response is not JSON.');
        return null;
      }
      if (status != 200 || decoded is! Map<String, Object?>) {
        err.writeln('cadence: ${url.path} gave $status: $text');
        return null;
      }
      return decoded;
  }
}

/// Gives the [trace] as text: a summary, then the path, the issues and the settlement.
///
/// The [trace] is `StoredTrace.data`.
String traceText(Map<String, Object?> trace) {
  final text = StringBuffer();
  final steps = [
    for (final step in trace['steps'] as List<Object?>? ?? const []) ?step as Map<String, Object?>?,
  ];
  final terminal = trace['terminalNode'];
  final duration = trace['duration'];
  text.writeln(
    [
      '${trace['status'] ?? '-'} at ${terminal ?? '-'}',
      trace['endpoint'] ?? 'no route',
      if (duration is num) _millis(duration),
      'request ${trace['requestId'] ?? '-'}',
    ].join(' · '),
  );
  final issues = [
    for (final step in steps)
      for (final issue in step['issues'] as List<Object?>? ?? const [])
        if (issue is Map<String, Object?>) (step, issue),
  ];
  text
    ..writeln()
    ..writeln('Path:');
  for (final step in steps) {
    if (step['type'] != 'node') continue;
    final mark = step['node'] == terminal ? ' <' : '';
    text.writeln(
      '  ${'${step['phase'] ?? '-'}'.padRight(12)} ${'${step['node'] ?? '-'}'.padRight(28)} ${step['answer'] ?? '-'}$mark',
    );
  }
  text
    ..writeln()
    ..writeln('Issues:');
  if (issues.isEmpty) text.writeln('  none');
  for (final (step, issue) in issues) {
    final pointer = issue['pointer'];
    final message = issue['message'];
    text.writeln(
      [
        '  ${issue['code'] ?? 'unknown'}',
        if (pointer is String && pointer.isNotEmpty) ' at $pointer',
        if (message != null) ': $message',
        ' (${step['node'] ?? step['type'] ?? '-'})',
      ].join(),
    );
  }
  final settlement = [
    for (final step in steps)
      switch (step['type']) {
        'work' => 'work ${step['kind'] ?? '-'}${step['workId'] == null ? '' : ' ${step['workId'] ?? ''}'}',
        'interceptor' =>
          'interceptor ${step['name'] ?? '-'}${step['calledNext'] == false ? ' (stopped the request)' : ''}',
        'safety_net' => 'safety net ${step['errorType'] ?? '-'}',
        'outbound' =>
          'outbound ${step['service'] ?? '-'} ${step['method'] ?? '-'} ${step['route'] ?? '-'} '
              '${step['status'] ?? 'no status'} ${_millis(step['took'])}',
        'note' => 'note ${step['key'] ?? '-'} = ${jsonEncode(step['value'])}',
        _ => null,
      },
  ].nonNulls;
  text
    ..writeln()
    ..writeln('Settlement:');
  if (settlement.isEmpty) text.writeln('  none');
  for (final line in settlement) {
    text.writeln('  $line');
  }
  return terminalText(text.toString());
}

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
