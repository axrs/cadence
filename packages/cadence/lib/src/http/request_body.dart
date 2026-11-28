/// The body of a request.
library;

import 'dart:async';
import 'dart:typed_data';

import 'package:cadence_contract/cadence_contract.dart';

/// The body of a request. An adapter gives the bytes in memory or as a stream.
///
/// Read the body with [bytes] or with [read], one time. [bytes] keeps its result, so a second call to [bytes] gives
/// the same result.
abstract interface class RequestBody {
  /// Makes a body that has no bytes.
  factory RequestBody.empty() => _BytesBody(Uint8List(0));

  /// Makes a body with [bytes] in memory.
  factory RequestBody.bytes(List<int> bytes) => _BytesBody(Uint8List.fromList(bytes));

  /// Makes a body that reads [stream]. [contentLength] is the length that the request declares, if any.
  factory RequestBody.stream(Stream<List<int>> stream, {int? contentLength}) => _StreamBody(stream, contentLength);

  /// The number of bytes, or `null` if it is not known before the body is read.
  int? get contentLength;

  /// Reads all bytes of the body.
  ///
  /// If the body has more than [limit] bytes, returns a [Fail] with `PayloadTooLarge` and stops the read. If the
  /// stream gives an error, returns a [Fail] with `Unexpected`. This method does not throw.
  ///
  /// If [idle] is not `null` and the stream gives no chunk for that time, returns a [Fail] with `RequestTimedOut`
  /// and stops the read. The first read sets [idle]: a later read gets the same result.
  Future<Checked<Uint8List>> bytes({required int limit, Duration? idle});

  /// Returns the bytes of the body as a stream. Do not call it after [bytes].
  Stream<List<int>> read();
}

Checked<Uint8List> _tooLarge(int limit) => Fail(Issues.single(PayloadTooLarge(limit)));

final class _BytesBody implements RequestBody {
  _BytesBody(Uint8List bytes) : _bytes = bytes.asUnmodifiableView();

  final Uint8List _bytes;

  @override
  int get contentLength => _bytes.length;

  @override
  Future<Checked<Uint8List>> bytes({required int limit, Duration? idle}) async =>
      _bytes.length > limit ? _tooLarge(limit) : Pass(_bytes);

  @override
  Stream<List<int>> read() => .value(_bytes);
}

final class _StreamBody implements RequestBody {
  _StreamBody(this._stream, this.contentLength);

  final Stream<List<int>> _stream;
  Future<Checked<Uint8List>>? _result;

  @override
  final int? contentLength;

  /// Reads the body one time, and keeps the result. Each call compares the bytes with its own [limit]. Thus a
  /// first read with a larger limit, for example in an authenticator, does not remove the limit of a later read.
  @override
  Future<Checked<Uint8List>> bytes({required int limit, Duration? idle}) async =>
      switch (await (_result ??= _collect(limit, idle))) {
        Pass(:final value) when value.length > limit => _tooLarge(limit),
        final result => result,
      };

  Future<Checked<Uint8List>> _collect(int limit, Duration? idle) async {
    final declared = contentLength;
    if (declared != null && declared > limit) return _tooLarge(limit);
    return _Collector(limit, idle).read(_stream);
  }

  @override
  Stream<List<int>> read() => _stream;
}

/// Reads the chunks of a stream into one list of bytes, with a limit of the size and of the idle time.
final class _Collector {
  _Collector(this.limit, this.idle);

  /// The largest number of bytes that the read accepts.
  final int limit;

  /// The longest time between two chunks, or `null` for no limit.
  final Duration? idle;

  final BytesBuilder _builder = BytesBuilder(copy: false);
  final Completer<Checked<Uint8List>> _done = Completer();
  late final StreamSubscription<List<int>> _subscription;

  /// The timer of the idle time. A new chunk replaces it.
  final List<Timer> _timers = [];

  /// Reads the [stream]. Gives the bytes, or a `Fail` if the body is too large, the time passes, or the stream fails.
  Future<Checked<Uint8List>> read(Stream<List<int>> stream) {
    _subscription = stream.listen(
      _add,
      onError: (Object error, StackTrace stackTrace) => _stop(Fail(Issues.single(Unexpected(error, stackTrace)))),
      onDone: () => _finish(Pass(_builder.takeBytes().asUnmodifiableView())),
      cancelOnError: true,
    );
    _wait();
    return _done.future;
  }

  /// Adds a [chunk]. If the body becomes larger than [limit], stops the read.
  void _add(List<int> chunk) {
    _builder.add(chunk);
    if (_builder.length > limit) return _stop(_tooLarge(limit));
    _wait();
  }

  /// Starts the time again at each chunk. If the time passes, stops the read.
  void _wait() {
    _cancelTimer();
    final idle = this.idle;
    if (idle == null) return;
    _timers.add(Timer(idle, () => _stop(Fail(Issues.single(RequestTimedOut(idle))))));
  }

  /// Cancels the timer of the idle time, if there is one.
  void _cancelTimer() {
    for (final timer in _timers) {
      timer.cancel();
    }
    _timers.clear();
  }

  /// Cancels the subscription, and gives the [result].
  void _stop(Checked<Uint8List> result) {
    unawaited(_subscription.cancel());
    _finish(result);
  }

  /// Gives the [result], if the read has no result.
  void _finish(Checked<Uint8List> result) {
    _cancelTimer();
    if (!_done.isCompleted) _done.complete(result);
  }
}
