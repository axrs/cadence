/// The public port of the supervisor, which copies each connection to a worker.
library;

import 'dart:async';
import 'dart:io';

import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_io/cadence_io.dart';

import 'proxied_socket.dart';
import 'supervisor.dart';

/// The public port of the supervisor.
///
/// The proxy accepts each connection on the public port, and copies its bytes to a worker and back. It gives the
/// connections to the ready workers of the [supervisor] in turn. If a worker does not accept a connection, the
/// proxy tries the next worker. If no worker is ready, the proxy closes the connection.
///
/// Before the bytes of the client, the proxy writes a first line with the [secret] and the address of the client.
/// The worker reads that line with [ProxiedServerSocket]. Thus `ClientIp` in the worker sees the real client.
final class SupervisorProxy {
  SupervisorProxy._(this.socket, this.supervisor, this.secret) : uri = serverUri(socket.address, socket.port);

  /// Opens the public port on [host] and [port] for the workers of [supervisor].
  ///
  /// The proxy binds the address that `bindAddress` gives for [host], for example `127.0.0.1` for `localhost`. If the
  /// name does not resolve or the port does not open, gives a `Fail` with `Unavailable`. This method does not throw.
  static Future<Checked<SupervisorProxy>> bind(
    Supervisor supervisor, {
    required String secret,
    Object host = 'localhost',
    int port = defaultPort,
  }) async {
    return switch (await bindServer(host, port)) {
      Fail(:final issues) => Fail(issues),
      Pass(value: final socket) => Pass(SupervisorProxy._(socket, supervisor, secret)),
    };
  }

  /// The public server socket.
  final ServerSocket socket;

  /// The supervisor of the workers.
  final Supervisor supervisor;

  /// The secret of the first line of each connection to a worker.
  final String secret;

  /// The public address, for example `http://localhost:8080`.
  final Uri uri;

  /// The public port, for example `8080`. If the proxy got port 0, this is the port that it opened.
  int get port => uri.port;

  var _next = 0;

  /// Starts to accept the connections.
  void start() => socket.listen((client) => unawaited(_copy(client)));

  /// Stops to accept connections. The connections that are open continue.
  Future<void> close() => socket.close();

  var _connections = 0;

  /// The number of client connections that the proxy copies now.
  int get connections => _connections;

  /// Copies the bytes of [client] to a worker, and the bytes of the worker to [client].
  ///
  /// When the worker ends the connection, the proxy sends the last bytes to [client], and then closes both sockets.
  /// Thus a client that does not close its side does not keep the sockets of the proxy open.
  Future<void> _copy(Socket client) async {
    final worker = await _connect();
    if (worker == null) return client.destroy();
    _connections++;
    final end = _ender(client, worker);
    worker.add(connectionLine(secret, client.remoteAddress, client.remotePort));
    unawaited(worker.addStream(client).then((_) => worker.close(), onError: end));
    unawaited(client.addStream(worker).then((_) => _closeThen(client, end), onError: end));
  }

  /// Gives the function that ends the connection of the [client] to the [worker]. Only the first call has an effect.
  void Function([Object?]) _ender(Socket client, Socket worker) {
    var ended = false;
    return ([_]) {
      if (ended) return;
      ended = true;
      _connections--;
      client.destroy();
      worker.destroy();
    };
  }

  /// Sends the last bytes to the [client], and then calls [end].
  static Future<void> _closeThen(Socket client, void Function([Object?]) end) async {
    try {
      await client.close().timeout(_closeWait);
    } on Object {
      // The client does not take the last bytes. Close both sockets now.
    }
    end();
  }

  /// The longest time that the proxy waits to send the last bytes to a client.
  static const _closeWait = Duration(seconds: 5);

  /// Connects to the next ready worker. If a worker does not accept, tries the next one. Gives `null` if no worker
  /// accepts.
  Future<Socket?> _connect() async {
    final urls = supervisor.urls;
    final indexes = urls.keys.toList()..sort();
    for (var attempt = 0; attempt < indexes.length; attempt++) {
      // The loop keeps the index in the range of the list.
      // ignore: avoid-unsafe-collection-methods
      final url = urls[indexes[_next++ % indexes.length]]!;
      try {
        return await Socket.connect(url.host, url.port, timeout: const Duration(seconds: 5));
      } on Object {
        // The worker is down. Try the next worker.
      }
    }
    return null;
  }

  @override
  String toString() => 'SupervisorProxy($uri)';
}
