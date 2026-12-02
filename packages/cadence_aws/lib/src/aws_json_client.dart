/// A call of an AWS API with the AWS JSON 1.1 protocol and SigV4.
library;

import 'dart:convert';
import 'dart:io';

import 'package:cadence_contract/cadence_contract.dart';

import 'sig_v4.dart';

/// Calls the [operation] of an AWS API with the JSON 1.1 protocol, and gives the output.
///
/// The [target] is the prefix of the header `x-amz-target`, for example `secretsmanager`. An error of the API gives a
/// `Fail` with `UpstreamFailed` for the [service], with the type and the message of the error. The [contentType]
/// tells the version of the protocol. This function does not throw.
Future<Checked<Map<String, Object?>>> awsJsonCall({
  required String service,
  required String target,
  required String operation,
  required Map<String, Object?> input,
  required SigV4 signer,
  required Uri endpoint,
  required DateTime Function() clock,
  required HttpClient http,
  String contentType = 'application/x-amz-json-1.1',
}) async {
  final body = utf8.encode(jsonEncode(input));
  final headers = {'content-type': contentType, 'x-amz-target': '$target.$operation'};
  try {
    final (status, text) = await postSigned(
      signer,
      http,
      endpoint: endpoint,
      at: clock(),
      headers: headers,
      body: body,
    );
    final data = jsonDataOf(text);
    if (status == 200) return Pass(data);
    return Fail(Issues.single(UpstreamFailed(service, cause: jsonErrorCause(data), upstreamStatus: status)));
  } on Object catch (error) {
    return Fail(Issues.single(UpstreamFailed(service, cause: error)));
  }
}

/// Signs the [body] and the [headers] at the time [at], and sends them to the [endpoint] as a `POST`.
///
/// Gives the status and the text of the response. This function can throw. The caller must catch the error.
Future<(int, String)> postSigned(
  SigV4 signer,
  HttpClient http, {
  required Uri endpoint,
  required DateTime at,
  required Map<String, String> headers,
  required List<int> body,
}) async {
  final signed = signer.signHeaders(method: 'POST', url: endpoint, at: at, headers: headers, body: body);
  final request = await http.postUrl(endpoint);
  for (final MapEntry(:key, :value) in {...headers, ...signed}.entries) {
    request.headers.set(key, value, preserveHeaderCase: true);
  }
  request.contentLength = body.length;
  request.add(body);
  final response = await request.close();
  return (response.statusCode, await utf8.decodeStream(response));
}

/// Gives the JSON object of the [text] of a response. An empty text is an empty object.
Map<String, Object?> jsonDataOf(String text) =>
    text.isEmpty ? const <String, Object?>{} : jsonDecode(text) as Map<String, Object?>;

/// Gives the cause of the JSON error [data]: the type of the error, and its message.
String jsonErrorCause(Map<String, Object?> data) =>
    '${'${data['__type'] ?? ''}'.split('#').last}: ${data['message'] ?? data['Message'] ?? ''}';
