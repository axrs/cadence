/// A server socket that keeps each open connection.
library;

import 'dart:async';
import 'dart:io';

/// A server socket that keeps each open connection. Then a server can close one connection at once.
///
/// `dart:io` has no method that closes the connection of one request. A server that listens on this socket can
/// close the connection of a client that does not read its response, with [destroy]. Give the socket to
/// `HttpServer.listenOn`.
final class TrackedServerSocket extends StreamView<Socket> implements ServerSocket {
  /// Makes the server socket that keeps the connections of [inner].
  TrackedServerSocket(ServerSocket inner) : this._(inner, {});

  TrackedServerSocket._(this._inner, this._open) : super(_inner.map((socket) => _keep(_open, socket)));

  final ServerSocket _inner;

  final Map<(String, int), Socket> _open;

  /// The number of open connections.
  int get openCount => _open.length;

  @override
  InternetAddress get address => _inner.address;

  @override
  int get port => _inner.port;

  @override
  Future<ServerSocket> close() async {
    await _inner.close();
    return this;
  }

  /// Closes each socket of [sockets], one after the other.
  ///
  /// `HttpServer.close` does not close a socket that `HttpServer.listenOn` got, so a server calls this method too. If
  /// a socket is already closed, the method continues with the next socket. This method does not throw.
  static Future<void> closeAll(Iterable<TrackedServerSocket> sockets) async {
    for (final socket in sockets) {
      try {
        await socket.close();
      } on Object {
        // The socket is already closed.
      }
    }
  }

  /// Closes the connection with the client at [remoteAddress] and [remotePort] at once, and discards the data that
  /// waits.
  ///
  /// Gives `false` if no open connection has this address and port. This method does not throw.
  bool destroy(String remoteAddress, int remotePort) {
    final socket = _open.remove((remoteAddress, remotePort));
    socket?.destroy();
    return socket != null;
  }

  static Socket _keep(Map<(String, int), Socket> open, Socket socket) {
    final (String, int) key;
    try {
      key = (socket.remoteAddress.address, socket.remotePort);
    } on Object {
      // The connection closed before the server got it.
      return socket;
    }
    open[key] = socket;
    socket.done.whenComplete(() {
      if (identical(open[key], socket)) open.remove(key);
    }).ignore();
    return socket;
  }
}
