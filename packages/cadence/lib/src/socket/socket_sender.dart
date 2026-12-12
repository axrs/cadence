/// The parts that send the text of a message to an open socket.
library;

import 'package:cadence_contract/cadence_contract.dart';

import 'connection.dart';

/// Sends text to the open sockets, and closes them.
///
/// On a server, [LocalSockets] holds the sockets of the adapter. On AWS Lambda, the sender calls the API Gateway
/// Management API.
abstract interface class SocketSender {
  /// Sends the [text] to the connection [id].
  ///
  /// If the connection is not open, returns a `Fail` with `NotFound`. This method does not throw.
  Future<Checked<void>> send(ConnectionId id, String text);

  /// Closes the connection [id]. If the connection is not open, returns a `Fail` with `NotFound`.
  Future<Checked<void>> close(ConnectionId id);
}

/// The sockets of one server process.
///
/// An adapter calls [reserve] before it gives the open request to the engine. Then the effects of `onOpen` can send
/// to the connection before the upgrade. The sender keeps these messages, and [attach] sends them. If the open fails,
/// the adapter calls [detach].
final class LocalSockets implements SocketSender {
  /// Makes a sender with no sockets.
  LocalSockets();

  final Map<ConnectionId, List<String>> _kept = {};

  final Map<ConnectionId, _Socket> _open = {};

  /// The ids of the reserved and the attached connections.
  Set<ConnectionId> get ids => {..._kept.keys, ..._open.keys};

  /// Keeps the messages to the connection [id] until [attach].
  void reserve(ConnectionId id) => _kept.putIfAbsent(id, () => []);

  /// Attaches the socket of the connection [id], and sends the messages that the sender kept.
  void attach(ConnectionId id, {required void Function(String text) send, required Future<void> Function() close}) {
    _open[id] = (send: send, close: close);
    (_kept.remove(id) ?? const []).forEach(send);
  }

  /// Removes the connection [id]. The sender drops the messages that it kept.
  void detach(ConnectionId id) {
    _kept.remove(id);
    _open.remove(id);
  }

  @override
  Future<Checked<void>> send(ConnectionId id, String text) async {
    if (_open[id] case final socket?) {
      socket.send(text);
      return Checked.ok;
    }
    final kept = _kept[id];
    if (kept == null) return _notOpen(id);
    kept.add(text);
    return Checked.ok;
  }

  @override
  Future<Checked<void>> close(ConnectionId id) async {
    final socket = _open.remove(id);
    final kept = _kept.remove(id);
    if (socket == null) return kept == null ? _notOpen(id) : Checked.ok;
    await socket.close();
    return Checked.ok;
  }

  @override
  String toString() => 'LocalSockets(${_open.length} open, ${_kept.length} reserved)';
}

typedef _Socket = ({void Function(String text) send, Future<void> Function() close});

Fail<void> _notOpen(ConnectionId id) =>
    Fail(Issues.single(const NotFound('connection'), hint: Because('The connection $id is not open.')));
