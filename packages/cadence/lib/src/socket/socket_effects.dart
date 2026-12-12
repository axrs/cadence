/// The effects that send a message to a socket, and close a socket.
library;

import 'dart:convert';

import 'package:cadence_contract/cadence_contract.dart';

import '../effect/effect_registry.dart';
import '../effect/effects.dart';
import 'connection.dart';
import 'socket_sender.dart';

/// The effect that sends one message to the connection [connectionId].
///
/// `ctx.effects.send` records it. The `Out` contract encodes the message when the handler records the effect. If the
/// contract refuses the message, the work fails, and the engine sends nothing.
final class SocketSend {
  /// Makes the effect with the Data of the message, or with the issues of the contract.
  const SocketSend(this.connectionId, this.message, {required this.contract});

  /// Encodes the [message] with the `Out` contract of [messages].
  static SocketSend of<Out>(SocketMessages<Object?, Out> messages, ConnectionId connectionId, Out message) =>
      SocketSend(
        connectionId,
        messages.outgoing.encode(message, direction: .effect),
        contract: messages.outgoing.name,
      );

  /// The name of the route of the effect.
  static const routeName = 'cadence.socket_send';

  /// The connection that gets the message.
  final ConnectionId connectionId;

  /// The Data of the message, or the issues of the `Out` contract.
  final Checked<Object?> message;

  /// The name of the `Out` contract.
  final String contract;

  @override
  String toString() => 'SocketSend($connectionId, $contract)';
}

/// The effect that closes the connection [connectionId].
final class SocketClose {
  /// Makes the effect.
  const SocketClose(this.connectionId);

  /// The name of the route of the effect.
  static const routeName = 'cadence.socket_close';

  /// The connection to close.
  final ConnectionId connectionId;

  @override
  bool operator ==(Object other) => other is SocketClose && other.connectionId == connectionId;

  @override
  int get hashCode => Object.hash(SocketClose, connectionId);

  @override
  String toString() => 'SocketClose($connectionId)';
}

/// The methods that record the effects of the sockets.
extension SocketEffects on Effects {
  /// Records a [message] to the connection [connectionId], with the `Out` contract of [messages].
  void send<Out>(SocketMessages<Object?, Out> messages, ConnectionId connectionId, Out message) =>
      record(SocketSend.of(messages, connectionId, message));

  /// Records the close of the connection [connectionId].
  void closeSocket(ConnectionId connectionId) => record(SocketClose(connectionId));
}

/// Gives the issues of each [SocketSend] in [effects] that its contract refused, or `null` if there are none.
Issues? refusedSends(Iterable<Object> effects) => Issues.tryOf([
  for (final effect in effects)
    if (effect case SocketSend(message: Fail(:final issues))) ...issues,
]);

/// The built-in effect routes of the sockets. Each route uses the [sender] after the commit.
List<EffectRoute<D>> socketEffectRoutes<D>(SocketSender sender) => [
  EffectRoute.afterCommit<SocketSend, D>(
    name: SocketSend.routeName,
    handle: (effect, ctx, deps) async => switch (effect.message) {
      Pass(:final value) => sender.send(effect.connectionId, jsonEncode(value)),
      Fail(:final issues) => Fail(issues),
    },
  ),
  EffectRoute.afterCommit<SocketClose, D>(
    name: SocketClose.routeName,
    handle: (effect, ctx, deps) => sender.close(effect.connectionId),
  ),
];
