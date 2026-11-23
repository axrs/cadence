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
    StreamSubscription<List<int>>? source;
    Timer? timer;
    void stop() {
      timer?.cancel();
      timer = null;
    }

    final out = StreamController<List<int>>(sync: true);
    out
      ..onListen = () {
        source = body.listen(
          out.add,
          onError: out.addError,
          onDone: () {
            stop();
            unawaited(out.close());
          },
        );
      }
      ..onPause = () {
        source?.pause();
        timer ??= Timer(limit, () {
          timer = null;
          stall();
        });
      }
      ..onResume = () {
        stop();
        source?.resume();
      }
      ..onCancel = () {
        stop();
        return source?.cancel();
      };
    return out.stream;
  }

  /// Calls the function that closes the connection. This method does not throw.
  void stall() {
    try {
      _onStall();
    } on Object {
      // The connection is already closed.
    }
  }
}
