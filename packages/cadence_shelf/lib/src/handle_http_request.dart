/// The answer to a `dart:io` request with a shelf handler, with no change to the headers.
library;

import 'dart:async';
import 'dart:io';

import 'package:shelf/shelf.dart' as shelf;

/// Answers the `dart:io` [request] with [handler], and writes the response.
///
/// Use it in place of `shelf_io.handleRequest`. The differences are:
///
/// - Each value of a repeated response header goes on its own line. `dart:io` does not join the values with a
///   comma.
/// - A response with no `Content-Type` has no `Content-Type`. `dart:io` does not add `text/plain`.
/// - The response has no `X-Powered-By` header.
///
/// As with `shelf_io`, the context of the shelf request has the connection at `shelf.io.connection_info`.
/// `ClientIp` reads the address of the peer from it.
///
/// The function reads the rest of the body of the request before it writes the response. If the handler does not
/// read the body, or cancels its subscription before the end, the function discards the rest. For example, the
/// engine stops at the limit of the body and gives a `413`. After a cancel, `dart:io` closes the connection, and the
/// client does not see the response. If the rest is larger than [unreadLimit] bytes, the function stops and closes
/// the connection. Then the client possibly does not see the response.
///
/// The response gets a `Date` header if it has none. If the length of the body is not known, the body goes in
/// chunks. If [handler] throws, the response is a `500` with no body. This function does not throw for an error of
/// the handler.
Future<void> handleHttpRequest(HttpRequest request, shelf.Handler handler, {int unreadLimit = 1 << 20}) async {
  final headers = <String, List<String>>{};
  request.headers.forEach((name, values) => headers[name] = values);
  headers.remove(HttpHeaders.transferEncodingHeader);
  final body = _Body(request);
  shelf.Response response;
  try {
    response = await handler(
      shelf.Request(
        request.method,
        request.requestedUri,
        protocolVersion: request.protocolVersion,
        headers: headers,
        body: body,
        context: {'shelf.io.connection_info': ?request.connectionInfo},
      ),
    );
  } on Object {
    response = shelf.Response.internalServerError();
  }
  if (!await body.finish(unreadLimit)) request.response.persistentConnection = false;
  await _write(response, request.response);
}

/// The body of a request. If the handler cancels its subscription, the body does not cancel the subscription to
/// the connection. It discards the data that remains, and [finish] waits for the end.
final class _Body extends Stream<List<int>> {
  _Body(this._source);

  final Stream<List<int>> _source;
  // The function [finish] or [_abandon] reads this subscription to the end, or cancels it.
  // ignore: cancel_subscriptions
  StreamSubscription<List<int>>? _subscription;
  Completer<bool>? _rest;
  var _ended = false;
  var _discarded = 0;
  var _limit = 0;

  @override
  StreamSubscription<List<int>> listen(
    void Function(List<int> event)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) {
    // ignore: cancel_subscriptions
    final subscription = _subscription = _source.listen(null);
    final guarded = _Guarded(this, subscription)
      ..onData(onData)
      ..onError(onError)
      ..onDone(onDone);
    if (cancelOnError ?? false) guarded._cancelOnError = true;
    return guarded;
  }

  /// Discards the data that remains after a cancel of the handler.
  void _abandon() {
    final subscription = _subscription!;
    final rest = _rest = Completer<bool>();
    if (_ended) return rest.complete(true);
    subscription
      ..onData((chunk) {
        _discarded += chunk.length;
        if (_discarded > _limit && !rest.isCompleted) {
          rest.complete(false);
          unawaited(subscription.cancel());
        }
      })
      ..onError((Object _) {
        if (!rest.isCompleted) rest.complete(false);
      })
      ..onDone(() {
        if (!rest.isCompleted) rest.complete(true);
      });
    if (subscription.isPaused) subscription.resume();
  }

  /// Waits until the client sent the whole body, and discards the data that the handler did not read.
  ///
  /// Gives `false` if more than [limit] bytes remain, or the connection gives an error. If the handler still reads
  /// the body, gives `true` and does not wait.
  Future<bool> finish(int limit) async {
    _limit = limit;
    if (_subscription == null) {
      listen(null).cancel().ignore();
    }
    return _rest?.future ?? Future.value(true);
  }
}

/// The subscription that the handler gets. A cancel discards the rest of the body, and does not close the
/// connection.
final class _Guarded implements StreamSubscription<List<int>> {
  _Guarded(this._body, this._inner);

  final _Body _body;
  final StreamSubscription<List<int>> _inner;
  var _cancelOnError = false;
  var _cancelled = false;

  @override
  Future<void> cancel() {
    if (!_cancelled) {
      _cancelled = true;
      _body._abandon();
    }
    return Future.value();
  }

  @override
  void onData(void Function(List<int> data)? handleData) => _inner.onData(handleData);

  @override
  void onError(Function? handleError) => _inner.onError((Object error, StackTrace stackTrace) {
    _body._ended = true;
    if (_cancelOnError) _cancelled = true;
    switch (handleError) {
      case final void Function(Object, StackTrace) both:
        both(error, stackTrace);
      case final void Function(Object) one:
        one(error);
      default:
        Zone.current.handleUncaughtError(error, stackTrace);
    }
  });

  @override
  void onDone(void Function()? handleDone) => _inner.onDone(() {
    _body._ended = true;
    handleDone?.call();
  });

  @override
  void pause([Future<void>? resumeSignal]) => _inner.pause(resumeSignal);

  @override
  void resume() => _inner.resume();

  @override
  bool get isPaused => _inner.isPaused;

  @override
  Future<E> asFuture<E>([E? futureValue]) {
    final result = Completer<E>();
    onDone(() => result.complete(futureValue as E));
    onError((Object error, StackTrace stackTrace) => result.completeError(error, stackTrace));
    return result.future;
  }
}

Future<void> _write(shelf.Response response, HttpResponse out) async {
  out
    ..statusCode = response.statusCode
    ..headers.chunkedTransferEncoding = false
    ..headers.removeAll(HttpHeaders.contentTypeHeader);
  for (final MapEntry(key: name, value: values) in response.headersAll.entries) {
    if (values.length > 1) out.headers.noFolding(name);
    out.headers.set(name, values);
  }
  final status = response.statusCode;
  if (response.contentLength == null && status >= 200 && status != 204 && status != 304) {
    out.headers.chunkedTransferEncoding = true;
  }
  if (!response.headers.containsKey(HttpHeaders.dateHeader)) out.headers.date = DateTime.now().toUtc();
  try {
    await out.addStream(response.read());
  } on Object {
    // The client closed the connection. Nothing can go to the client now.
  }
  await out.close();
}
