/// The commands `cadence explain` and `cadence trace`. They use the explorer of `cadence dev`.
library;

import 'dart:convert';
import 'dart:io';

import 'package:cadence_contract/cadence_contract.dart';

import 'exit_codes.dart';

part 'trace_options.dart';
part 'trace_text.dart';

/// Sends a request to the explorer of `cadence dev`, and gives the status and the text of the response.
///
/// If [body] is `null`, the request is `GET`. Else it is `POST` with the JSON [body]. A failure gives `Fail` with
/// `Unavailable`. The function does not throw.
typedef DevApi = Future<Checked<(int, String)>> Function(Uri url, {String? body});

/// A [DevApi] with the `HttpClient` of `dart:io`.
///
/// If the request cannot reach the server, gives a `Fail`.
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
