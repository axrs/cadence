/// The body of a request that a server reads to the end.
library;

import 'dart:async';

/// The body of a request that a server reads to the end, also if the handler stops before the end.
///
/// If the handler cancels its subscription, the body does not cancel the subscription to the connection. It
/// discards the data that remains. Call [finish] after the handler, and write the response after it.
///
/// For example, the engine refuses a chunked body when it gets more than the limit, and cancels its subscription.
/// After that cancel, `dart:io` closes the connection, and the client does not see the `413`.
///
/// ```dart
/// final body = GuardedBody(request.read());
/// final response = await handler(request.change(body: body));
/// await body.finish();
/// ```
final class GuardedBody extends Stream<List<int>> {
  /// Makes the guarded body of the bytes of [_source].
  GuardedBody(this._source);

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
    // The method of `Stream` has this type.
    // ignore: prefer-explicit-function-type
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
  /// Gives `false` if more than [limit] bytes remain, or the connection gives an error. Then close the connection
  /// after the response. If the handler still reads the body, gives `true` and does not wait. Call it one time.
  ///
  /// If [wait] is not `null` and the rest of the body does not come in that time, gives `false`. The body continues
  /// to discard the data, because a cancel closes the connection before the response. Give [Duration.zero] after a
  /// `408`: the client stopped in the body, so do not wait for it.
  Future<bool> finish({int limit = defaultUnreadLimit, Duration? wait}) async {
    _limit = limit;
    if (_subscription == null) {
      listen(null).cancel().ignore();
    }
    final rest = _rest;
    if (rest == null) return true;
    if (wait == null || rest.isCompleted) return rest.future;
    return rest.future.timeout(wait, onTimeout: () => false);
  }

  /// The default limit of [finish]: the most bytes of a body that a server discards after the handler, 1 MiB.
  static const defaultUnreadLimit = 1 << 20;

  /// The default time that [finish] waits for the rest of a body that the engine did not read: 30 seconds.
  static const defaultUnreadWait = Duration(seconds: 30);

  /// The time that [finish] waits after a response with the [status]: zero after a `408`, else [limit].
  ///
  /// A client can send the headers and then no more bytes. Thus the wait has a limit, so that the client does not
  /// keep the connection open with no response.
  static Duration waitAfter(int status, {Duration limit = defaultUnreadWait}) => status == 408 ? .zero : limit;
}

/// The subscription that the handler gets. A cancel discards the rest of the body, and does not close the
/// connection.
final class _Guarded implements StreamSubscription<List<int>> {
  _Guarded(this._body, this._inner);

  final GuardedBody _body;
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
  // The method of `StreamSubscription` has this type.
  // ignore: prefer-explicit-function-type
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
