/// A local HTTP server with the Runtime API of AWS Lambda, for tests of a compiled bootstrap.
library;

import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';

import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_lambda/cadence_lambda.dart';

/// The answer of a function to one invocation: the payload of the response, or the error.
final class MkInvocationResult {
  /// Makes the result of the invocation [requestId].
  const MkInvocationResult(this.requestId, {this.payload, this.error});

  /// The id of the invocation.
  final String requestId;

  /// The payload of `/invocation/{id}/response`, decoded from JSON, or `null`.
  final Object? payload;

  /// The error of `/invocation/{id}/error`, or `null`.
  final LambdaError? error;

  /// Whether the function sent an error.
  bool get failed => error != null;

  @override
  String toString() => 'MkInvocationResult($requestId, ${error ?? payload ?? 'null'})';
}

/// A real HTTP server with the Runtime API of AWS Lambda, on the loopback address.
///
/// `MkRuntimeApi` is a client in memory. This server is for a process that uses HTTP, for example the compiled
/// bootstrap:
///
/// 1. Call [start], and give [api] to the process as `AWS_LAMBDA_RUNTIME_API`.
/// 2. Put each event in the queue with [enqueue].
/// 3. Wait for the answer with [result], or for an error of the start with [initError].
/// 4. Call [stop].
///
/// As the real Runtime API does, `GET /invocation/next` waits until there is an event. [stop] answers each waiting
/// `next` with `503`, so the loop of the runtime stops. [log] keeps each request in sequence. This class does not
/// throw.
final class FakeRuntimeApiServer {
  /// Makes the server. Each invocation has the [functionArn].
  FakeRuntimeApiServer({this.functionArn = 'arn:aws:lambda:us-east-1:000000000000:function:test'});

  /// The ARN of the function in each invocation.
  final String functionArn;

  HttpServer? _server;
  final _queue = Queue<({String requestId, Duration timeout, String body, String? traceId})>();
  final _waiting = Queue<HttpRequest>();
  final _results = <String, Completer<MkInvocationResult>>{};
  final _initErrors = Queue<LambdaError>();
  Completer<void>? _initSignal;
  final _log = <String>[];
  var _count = 0;

  /// Each request to the server, in sequence, for example `GET /invocation/next`.
  List<String> get log => .unmodifiable(_log);

  /// The value of `AWS_LAMBDA_RUNTIME_API`: the host and the port, for example `127.0.0.1:49152`. It is `null`
  /// before [start].
  String? get api => switch (_server) {
    final server? => '${server.address.address}:${server.port}',
    null => null,
  };

  /// Opens the server on a free port of the loopback address, and gives its URL.
  ///
  /// If the port does not open, gives a `Fail` with `Unavailable`.
  Future<Checked<Uri>> start() async {
    try {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      _server = server;
      server.listen((request) => unawaited(_handle(request)));
      return Pass(Uri(scheme: 'http', host: server.address.address, port: server.port));
    } on Object catch (error) {
      return Fail(
        Issues.single(const Unavailable(), hint: Because('The Runtime API did not open. The error was: $error.')),
      );
    }
  }

  /// Puts the [event] in the queue, and gives the id of its invocation.
  ///
  /// The default [requestId] is `request-N`, where N is the number of the event. The deadline is [timeout] after the
  /// function gets the event. [traceId] is the X-Ray trace header of the invocation.
  String enqueue(Object? event, {String? requestId, Duration timeout = const Duration(seconds: 3), String? traceId}) {
    final id = requestId ?? 'request-${++_count}';
    _results[id] = Completer<MkInvocationResult>();
    _queue.add((requestId: id, timeout: timeout, body: jsonEncode(event), traceId: traceId));
    _deliver();
    return id;
  }

  /// Waits for the answer of the invocation [requestId].
  ///
  /// If the invocation is not in the queue, or if the function does not answer before [timeout], gives a `Fail`.
  Future<Checked<MkInvocationResult>> result(String requestId, {Duration timeout = const Duration(seconds: 30)}) async {
    final waiting = _results[requestId];
    if (waiting == null) return Fail(Issues.single(NotFound('invocation', id: requestId)));
    try {
      return Pass(await waiting.future.timeout(timeout));
    } on TimeoutException {
      return Fail(Issues.single(const Unavailable(), hint: Because('$requestId had no answer in $timeout.')));
    }
  }

  /// Waits for the error of the start of the function, from `/init/error`.
  ///
  /// If the function does not send one before [timeout], gives a `Fail`.
  Future<Checked<LambdaError>> initError({Duration timeout = const Duration(seconds: 30)}) async {
    if (_initErrors.isEmpty) {
      final signal = _initSignal ??= Completer<void>();
      try {
        await signal.future.timeout(timeout);
      } on TimeoutException {
        return Fail(Issues.single(const Unavailable(), hint: Because('No init error in $timeout.')));
      }
    }
    return Pass(_initErrors.removeFirst());
  }

  /// Answers each waiting `next` with `503`, and closes the server.
  Future<void> stop() async {
    while (_waiting.isNotEmpty) {
      final request = _waiting.removeFirst();
      try {
        request.response.statusCode = HttpStatus.serviceUnavailable;
        await request.response.close();
      } on Object {
        // The client closed the connection.
      }
    }
    await _server?.close(force: true);
    _server = null;
  }

  Future<void> _handle(HttpRequest request) async {
    final path = request.uri.path.replaceFirst('/2018-06-01/runtime', '');
    _log.add('${request.method} $path');
    final segments = path.split('/').where((segment) => segment.isNotEmpty).toList();
    try {
      switch ((request.method, segments)) {
        case ('GET', ['invocation', 'next']):
          _waiting.add(request);
          _deliver();
        case ('POST', ['invocation', final id, final kind]) when kind == 'response' || kind == 'error':
          await _onResult(id, request, isError: kind == 'error');
        case ('POST', ['init', 'error']):
          await _onInitError(request);
        default:
          await _answer(request, HttpStatus.notFound);
      }
    } on Object {
      // The client closed the connection. The server keeps its state.
    }
  }

  /// Completes the invocation [id] with the response or the error in the body of the [request].
  ///
  /// If the invocation is not open, answers `400`.
  Future<void> _onResult(String id, HttpRequest request, {required bool isError}) async {
    final body = await utf8.decodeStream(request);
    final waiting = _results[id];
    if (waiting == null || waiting.isCompleted) return _answer(request, HttpStatus.badRequest);
    waiting.complete(
      isError
          ? MkInvocationResult(id, error: _error(body, request.headers))
          : MkInvocationResult(id, payload: _decode(body)),
    );
    await _answer(request, HttpStatus.accepted);
  }

  /// Keeps the initialization error in the body of the [request], and tells the waiting test.
  Future<void> _onInitError(HttpRequest request) async {
    _initErrors.add(_error(await utf8.decodeStream(request), request.headers));
    _initSignal?.complete();
    _initSignal = null;
    await _answer(request, HttpStatus.accepted);
  }

  /// Gives the first event of the queue to the first waiting `next`, while both have one.
  void _deliver() {
    while (_queue.isNotEmpty && _waiting.isNotEmpty) {
      final (:requestId, :timeout, :body, :traceId) = _queue.removeFirst();
      final response = _waiting.removeFirst().response;
      final deadline = DateTime.now().toUtc().add(timeout).millisecondsSinceEpoch;
      response.headers
        ..contentType = .json
        ..set('lambda-runtime-aws-request-id', requestId)
        ..set('lambda-runtime-deadline-ms', '$deadline')
        ..set('lambda-runtime-invoked-function-arn', functionArn);
      if (traceId != null) response.headers.set('lambda-runtime-trace-id', traceId);
      response.write(body);
      unawaited(response.close().catchError((Object _) {}));
    }
  }

  static Future<void> _answer(HttpRequest request, int status) async {
    request.response.statusCode = status;
    await request.response.close();
  }

  static Object? _decode(String body) {
    try {
      return jsonDecode(body);
    } on FormatException {
      return body;
    }
  }

  static LambdaError _error(String body, HttpHeaders headers) {
    final data = _decode(body);
    final map = data is Map<String, Object?> ? data : const <String, Object?>{};
    return LambdaError(
      map['errorType'] as String? ?? headers.value('lambda-runtime-function-error-type') ?? 'Unknown',
      map['errorMessage'] as String? ?? body,
      stackTrace: [...?(map['stackTrace'] as List<Object?>?)?.map((line) => '${line ?? ''}')],
    );
  }
}
