/// The client of the Runtime API of AWS Lambda.
library;

import 'dart:convert';
import 'dart:io';

import 'package:cadence_contract/cadence_contract.dart';

import 'invocation.dart';
import 'lambda_error.dart';

/// The client of the Runtime API of AWS Lambda.
///
/// No method throws. If the Runtime API does not answer, or answers with an unexpected status, the method gives a
/// `Fail` with `Unavailable`. The hint of the issue tells the problem.
abstract interface class LambdaRuntimeClient {
  /// Gets the next invocation: `GET /2018-06-01/runtime/invocation/next`. The call waits until an invocation comes.
  ///
  /// If the call to the Runtime API fails, gives a `Fail`.
  Future<Checked<Invocation>> next();

  /// Sends the [payload] as the response of the invocation [requestId]. The client encodes the payload as JSON.
  ///
  /// If the call to the Runtime API fails, gives a `Fail`.
  Future<Checked<void>> respond(String requestId, Object? payload);

  /// Sends the [body] as a streamed response of the invocation [requestId], with the [contentType].
  ///
  /// The response goes in chunks, with the response mode `streaming`. If the [body] fails, the client stops the
  /// request and gives a `Fail`. The Runtime API then gets no complete response.
  Future<Checked<void>> stream(String requestId, Stream<List<int>> body, {required String contentType});

  /// Reports the [error] of the invocation [requestId]. Use it only if the runtime cannot make a response.
  ///
  /// If the call to the Runtime API fails, gives a `Fail`.
  Future<Checked<void>> error(String requestId, LambdaError error);

  /// Reports the [error] of the start of the runtime. Then Lambda stops the execution environment.
  ///
  /// If the call to the Runtime API fails, gives a `Fail`.
  Future<Checked<void>> initError(LambdaError error);
}

/// A [LambdaRuntimeClient] over HTTP, with one persistent `HttpClient`.
///
/// The [api] is the value of `AWS_LAMBDA_RUNTIME_API`, a host and a port, for example `127.0.0.1:9001`.
final class HttpLambdaRuntimeClient implements LambdaRuntimeClient {
  /// Makes the client for the [api]. Give [client] only in a test.
  HttpLambdaRuntimeClient(this.api, {HttpClient? client})
    : _client = (client ?? HttpClient())
        // The call to `next` waits for an invocation with no limit. Keep the connection open between calls.
        ..idleTimeout = const Duration(days: 1);

  /// The host and the port of the Runtime API.
  final String api;

  final HttpClient _client;

  Uri _uri(String path) => Uri.parse('http://$api/2018-06-01/runtime/$path');

  @override
  Future<Checked<Invocation>> next() async {
    final HttpClientResponse response;
    final String body;
    try {
      response = await (await _client.getUrl(_uri('invocation/next'))).close();
      body = await utf8.decodeStream(response);
    } on Object catch (error) {
      return _unavailable('GET invocation/next failed: $error');
    }
    if (response.statusCode != HttpStatus.ok) {
      return _unavailable('GET invocation/next gave ${response.statusCode}: $body');
    }
    return _invocationOf(response.headers, body);
  }

  /// Gives the invocation of the [headers] and the JSON [body] of a response of `invocation/next`.
  ///
  /// If the headers have no request id or no deadline, gives a `Fail`. A body that is not JSON gives no payload.
  static Checked<Invocation> _invocationOf(HttpHeaders headers, String body) {
    final requestId = headers.value('lambda-runtime-aws-request-id');
    final deadline = int.tryParse(headers.value('lambda-runtime-deadline-ms') ?? '');
    if (requestId == null || deadline == null) {
      return _unavailable('GET invocation/next gave no request id or no deadline');
    }
    Object? payload;
    try {
      payload = jsonDecode(body);
    } on FormatException {
      payload = null;
    }
    return Pass(
      Invocation(
        requestId: requestId,
        deadline: DateTime.fromMillisecondsSinceEpoch(deadline, isUtc: true),
        functionArn: headers.value('lambda-runtime-invoked-function-arn') ?? '',
        traceId: headers.value('lambda-runtime-trace-id'),
        payload: payload,
      ),
    );
  }

  @override
  Future<Checked<void>> respond(String requestId, Object? payload) =>
      _post('invocation/${Uri.encodeComponent(requestId)}/response', payload);

  @override
  Future<Checked<void>> stream(String requestId, Stream<List<int>> body, {required String contentType}) async {
    final path = 'invocation/${Uri.encodeComponent(requestId)}/response';
    final HttpClientRequest request;
    switch (await _openStream(path, contentType)) {
      case Fail(:final issues):
        return Fail(issues);
      case Pass(:final value):
        request = value;
    }
    try {
      await request.addStream(body);
    } on Object catch (error) {
      request.abort(error);
      return _unavailable('POST $path: the body failed: $error');
    }
    try {
      return await _accepted(path, request);
    } on Object catch (error) {
      return _unavailable('POST $path failed: $error');
    }
  }

  /// Opens a `POST` to [path] for a streamed body of the [contentType], with no buffer.
  Future<Checked<HttpClientRequest>> _openStream(String path, String contentType) async {
    try {
      final request = await _client.postUrl(_uri(path));
      request.headers
        ..chunkedTransferEncoding = true
        ..set('lambda-runtime-function-response-mode', 'streaming')
        ..set(HttpHeaders.contentTypeHeader, contentType);
      request.bufferOutput = false;
      return Pass(request);
    } on Object catch (error) {
      return _unavailable('POST $path failed: $error');
    }
  }

  /// Closes the [request] to [path], and gives a `Fail` if the Runtime API does not answer `202`.
  ///
  /// This method can throw. The caller must catch the error.
  static Future<Checked<void>> _accepted(String path, HttpClientRequest request) async {
    final response = await request.close();
    // Read the whole response before the check. Then the connection is free again.
    // ignore: move-variable-closer-to-its-usage
    final text = await utf8.decodeStream(response);
    if (response.statusCode != HttpStatus.accepted) {
      return _unavailable('POST $path gave ${response.statusCode}: $text');
    }
    return Checked.ok;
  }

  @override
  Future<Checked<void>> error(String requestId, LambdaError error) =>
      _post('invocation/${Uri.encodeComponent(requestId)}/error', error.toJson(), errorType: error.type);

  @override
  Future<Checked<void>> initError(LambdaError error) => _post('init/error', error.toJson(), errorType: error.type);

  /// Posts [payload] as JSON to [path]. The Runtime API answers `202` if it accepts the post.
  Future<Checked<void>> _post(String path, Object? payload, {String? errorType}) async {
    final String text;
    try {
      text = jsonEncode(payload);
    } on Object catch (error) {
      return _unavailable('POST $path: the payload is not JSON: $error');
    }
    try {
      final request = await _client.postUrl(_uri(path));
      request.headers.contentType = .json;
      if (errorType != null) request.headers.set('lambda-runtime-function-error-type', errorType);
      request.add(utf8.encode(text));
      return await _accepted(path, request);
    } on Object catch (error) {
      return _unavailable('POST $path failed: $error');
    }
  }

  static Fail<T> _unavailable<T>(String reason) => .new(Issues.single(const Unavailable(), hint: Because(reason)));

  /// Closes the connection to the Runtime API. Do not call a method after [close].
  void close() => _client.close(force: true);
}
