/// A test client of a socket endpoint, with no server.
library;

import 'dart:async';
import 'dart:convert';

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:matcher/expect.dart' show fail;

/// A test client of a socket endpoint: it opens a socket in the engine, sends messages, and records the answers.
///
/// The app must give `Sockets(sender: LocalSockets())`. `MkSocket` runs the same steps as a server, with no socket:
///
/// ```dart
/// final socket = await MkSocket.open(app, '/rooms/lobby/chat', headers: {'authorization': 'Bearer usr_ada'});
/// await socket.send({'text': 'hello'});
/// expect(socket.messages, [{'text': 'ada: hello'}]);
/// ```
final class MkSocket {
  MkSocket._(this.app, this.id, this.response);

  static var _count = 0;

  /// Opens a socket to the [path] with the [headers], as a `GET` with `Upgrade: websocket`.
  ///
  /// The engine runs the open through the decision diagram, then the work after the response. If the engine refuses
  /// the open, [isOpen] is `false`, and [response] is the refusal. If the app has no `LocalSockets`, the test fails.
  static Future<MkSocket> open(App<Object?, Object?> app, String path, {Map<String, String> headers = const {}}) async {
    final sockets = _socketsOf(app);
    final id = ConnectionId('mk_conn_${++_count}');
    sockets.reserve(id);
    final handled = await app.handle(_openRequest(path, headers, id));
    await handled.afterResponse?.call();
    final socket = MkSocket._(app, id, handled.response);
    if (handled.socket == null) {
      sockets.detach(id);
      return socket;
    }
    sockets.attach(id, send: socket._texts.add, close: socket._closeFromServer);
    return socket;
  }

  /// The app of the socket endpoint.
  final App<Object?, Object?> app;

  /// The id of the connection.
  final ConnectionId id;

  /// The response of the open: `101` if the engine accepted it.
  final RawResponse response;

  final List<String> _texts = [];

  final Completer<void> _closed = Completer();

  /// Whether the engine accepted the open.
  bool get isOpen => response.status == 101;

  /// Whether the server closed the socket, for example with `ctx.effects.closeSocket`.
  bool get closedByServer => _closed.isCompleted;

  /// The text of each message that the socket got, in sequence.
  List<String> get texts => List.unmodifiable(_texts);

  /// The decoded JSON of each message that the socket got, in sequence.
  List<Object?> get messages => [for (final text in _texts) jsonDecode(text)];

  /// The problem of each `error` message that the socket got, in sequence.
  List<Map<String, Object?>> get errors => [
    for (final message in messages)
      if (message case {'type': 'error', 'problem': final Map<String, Object?> problem}) problem,
  ];

  /// Sends the [message]: a `String` as it is, else its JSON. Gives the result of `SocketRunner.message`.
  ///
  /// The future completes after the commit and after the effects of the message.
  Future<Checked<void>> send(Object? message) =>
      app.socketRunner.message(id, message is String ? message : jsonEncode(message));

  /// Closes the socket from the client. The engine runs `onClose` and removes the connection.
  Future<Checked<void>> close() async {
    _socketsOf(app).detach(id);
    return app.socketRunner.close(id);
  }

  Future<void> _closeFromServer() async {
    if (!_closed.isCompleted) _closed.complete();
  }

  @override
  String toString() => 'MkSocket($id, ${_texts.length} messages)';
}

LocalSockets _socketsOf(App<Object?, Object?> app) => switch (app.socketSender) {
  final LocalSockets sockets => sockets,
  final other => fail('MkSocket: the app must give Sockets(sender: LocalSockets()), not $other.'),
};

RawRequest _openRequest(String path, Map<String, String> headers, ConnectionId id) => RawRequest(
  method: .get,
  uri: Uri.parse(path),
  headers: Headers.of({'upgrade': 'websocket', 'connection': 'Upgrade', ...headers}),
  body: RequestBody.empty(),
  meta: RequestMeta(requestId: RequestId('req_$id'), source: 'mk_socket', connectionId: id),
);
