/// An in-memory Runtime API of AWS Lambda.
library;

import 'dart:collection';
import 'dart:convert';

import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_lambda/cadence_lambda.dart';

/// A `LambdaRuntimeClient` in memory, for tests of the invocation loop.
///
/// 1. Put each event in the queue with [enqueue].
/// 2. Give the fake to `LambdaRuntime`, and call `serveInvocations`.
/// 3. Read the answers with [takeResponse], [takeStream], [takeError] and [takeInitError].
///
/// If the queue is empty, `next` gives a `Fail` with `Unavailable`. Thus the loop stops after the last event, and
/// `serveInvocations` gives that `Fail`. [log] keeps each call to the Runtime API in sequence, as the path of the
/// HTTP request. The fake encodes each response and each error as JSON, as the real Runtime API does.
final class MkRuntimeApi implements LambdaRuntimeClient {
  /// Makes the Runtime API with an empty queue.
  MkRuntimeApi({this.functionArn = 'arn:aws:lambda:us-east-1:000000000000:function:test'});

  /// The ARN of the function in each invocation.
  final String functionArn;

  final _queue = Queue<_Pending>();
  final _responses = Queue<(String, Object?)>();
  final _streams = Queue<StreamedResponse>();
  final _errors = Queue<(String, LambdaError)>();
  final _initErrors = Queue<LambdaError>();
  final _log = <String>[];
  var _count = 0;

  /// Each call to the Runtime API, in sequence, for example `GET /invocation/next` or
  /// `POST /invocation/request-1/response`.
  List<String> get log => .unmodifiable(_log);

  /// Puts the [event] in the queue, and gives the id of its invocation.
  ///
  /// The default [requestId] is `request-N`, where N is the number of the event. The deadline is [timeout] after the
  /// call to `next`. [traceId] is the X-Ray trace header of the invocation.
  String enqueue(
    Object? event, {
    String? requestId,
    Duration timeout = const Duration(seconds: 3),
    String? traceId,
  }) {
    final id = requestId ?? 'request-${++_count}';
    _queue.add((requestId: id, timeout: timeout, payload: _copy(event), traceId: traceId));
    return id;
  }

  /// The number of events that `next` did not give yet.
  int get pending => _queue.length;

  @override
  Future<Checked<Invocation>> next() async {
    _log.add('GET /invocation/next');
    if (_queue.isEmpty) {
      return Fail(Issues.single(const Unavailable(), hint: const Because('MkRuntimeApi has no more events.')));
    }
    final (:requestId, :timeout, :payload, :traceId) = _queue.removeFirst();
    return Pass(
      Invocation(
        requestId: requestId,
        deadline: DateTime.now().toUtc().add(timeout),
        functionArn: functionArn,
        payload: payload,
        traceId: traceId,
      ),
    );
  }

  @override
  Future<Checked<void>> respond(String requestId, Object? payload) async {
    _log.add('POST /invocation/$requestId/response');
    final Object? encoded;
    try {
      encoded = _copy(payload);
    } on Object catch (error) {
      return Fail(
        Issues.single(const Malformed('json'), hint: Because('The payload is not JSON. The error was: $error.')),
      );
    }
    _responses.add((requestId, encoded));
    return Checked.ok;
  }

  @override
  Future<Checked<void>> stream(String requestId, Stream<List<int>> body, {required String contentType}) async {
    _log.add('POST /invocation/$requestId/response');
    final List<int> bytes;
    try {
      bytes = await body.fold<List<int>>([], (all, chunk) => all..addAll(chunk));
    } on Object catch (error) {
      return Fail(
        Issues.single(const Unavailable(), hint: Because('The body of the stream failed. The error was: $error.')),
      );
    }
    _streams.add((requestId: requestId, contentType: contentType, bytes: List.unmodifiable(bytes)));
    return Checked.ok;
  }

  @override
  Future<Checked<void>> error(String requestId, LambdaError error) async {
    _log.add('POST /invocation/$requestId/error');
    _errors.add((requestId, _copyError(error)));
    return Checked.ok;
  }

  @override
  Future<Checked<void>> initError(LambdaError error) async {
    _log.add('POST /init/error');
    _initErrors.add(_copyError(error));
    return Checked.ok;
  }

  /// Takes the oldest response that the fake did not give yet.
  ///
  /// If there is no response, or if the payload is not a JSON object, gives a `Fail`. Use [takePayload] for a
  /// payload of a different type.
  Checked<Map<String, Object?>> takeResponse() => switch (takePayload()) {
    Pass(value: final Map<String, Object?> map) => Pass(map),
    Pass(:final value) => Fail(
      Issues.single(const Malformed('json'), hint: Because('The payload is not a JSON object: ${value ?? 'null'}.')),
    ),
    Fail(:final issues) => Fail(issues),
  };

  /// Takes the payload of the oldest response that the fake did not give yet. If there is none, gives a `Fail`.
  Checked<Object?> takePayload() {
    if (_responses.isEmpty) return Fail(Issues.single(const NotFound('response')));
    return Pass(_responses.removeFirst().$2);
  }

  /// Takes the oldest streamed response that the fake did not give yet. If there is none, gives a `Fail`.
  Checked<StreamedResponse> takeStream() {
    if (_streams.isEmpty) return Fail(Issues.single(const NotFound('streamed response')));
    return Pass(_streams.removeFirst());
  }

  /// Takes the oldest error of an invocation that the fake did not give yet. If there is none, gives a `Fail`.
  Checked<LambdaError> takeError() {
    if (_errors.isEmpty) return Fail(Issues.single(const NotFound('invocation error')));
    return Pass(_errors.removeFirst().$2);
  }

  /// Takes the oldest init error that the fake did not give yet. If there is none, gives a `Fail`.
  Checked<LambdaError> takeInitError() {
    if (_initErrors.isEmpty) return Fail(Issues.single(const NotFound('init error')));
    return Pass(_initErrors.removeFirst());
  }

  static Object? _copy(Object? value) => jsonDecode(jsonEncode(value));

  static LambdaError _copyError(LambdaError error) =>
      .new(error.type, error.message, stackTrace: List.unmodifiable(error.stackTrace));
}

/// A streamed response that `MkRuntimeApi` got: the id of the invocation, the content type and every byte.
typedef StreamedResponse = ({String requestId, String contentType, List<int> bytes});

typedef _Pending = ({String requestId, Duration timeout, Object? payload, String? traceId});
