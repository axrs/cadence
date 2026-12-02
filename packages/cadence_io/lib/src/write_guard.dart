/// The time limit of a client that does not read the response.
library;

import 'dart:async';

import 'tracked_server_socket.dart';

/// A time limit for each write of a response body to a client.
///
/// The server sends the body as a stream. If the client does not read, the server pauses the stream. If one pause is
/// longer than [limit], the guard calls the function that closes the connection, one time. A slow body does not
/// start the timer. Only a slow client starts it.
final class WriteGuard {
  /// Makes the guard with the [limit], and [onStall], which closes the connection.
  const WriteGuard(this.limit, void Function() onStall) : _onStall = onStall;

  /// Makes the guard with the [limit]. On a stall, the guard closes the connection of the client at [address] and
  /// [port] on [sockets].
  WriteGuard.forPeer(Duration limit, TrackedServerSocket sockets, {required String address, required int port})
    : this(limit, () => sockets.destroy(address, port));

  /// The key of the write timeout, a `Duration`, in the context of a shelf response.
  static const contextKey = 'cadence.write_timeout';

  /// The longest time that one write can wait for the client.
  final Duration limit;

  final void Function() _onStall;

  /// Gives [body] with the time limit. The result is a single-subscription stream.
  Stream<List<int>> stream(Stream<List<int>> body) {
    final timer = _stallTimer();
    StreamSubscription<List<int>>? source;
    final out = StreamController<List<int>>(sync: true);
    out
      ..onListen = () {
        source = _forward(body, out, timer.stop);
      }
      ..onPause = () {
        source?.pause();
        timer.start();
      }
      ..onResume = () {
        timer.stop();
        source?.resume();
      }
      ..onCancel = () {
        timer.stop();
        return source?.cancel();
      };
    return out.stream;
  }

  /// Gives the functions that start and stop the timer of a stall.
  ///
  /// If the timer is on, `start` does not start it again. If the timer stops after [limit], it closes the connection.
  ({void Function() start, void Function() stop}) _stallTimer() {
    Timer? timer;
    void stop() {
      timer?.cancel();
      timer = null;
    }

    void start() => timer ??= Timer(limit, () {
      timer = null;
      stall();
    });
    return (start: start, stop: stop);
  }

  /// Sends the events of the [body] to [out]. When the body is done, calls [stop] and closes [out].
  static StreamSubscription<List<int>> _forward(
    Stream<List<int>> body,
    StreamController<List<int>> out,
    void Function() stop,
  ) => body.listen(
    out.add,
    onError: out.addError,
    onDone: () {
      stop();
      unawaited(out.close());
    },
  );

  /// Calls the function that closes the connection. This method does not throw.
  void stall() {
    try {
      _onStall();
    } on Object {
      // The connection is already closed.
    }
  }
}
