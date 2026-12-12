/// The handler of the chat socket of the showcase.
library;

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:showcase_contracts/showcase_contracts.dart';

/// Keeps the room of each open, and answers each line with the subject and the room.
final class ChatHandler extends SocketHandler<String, ChatLine, ChatLine> {
  /// Makes the handler.
  const ChatHandler();

  @override
  Future<Checked<Map<String, Object?>>> onOpen(String incoming, RequestContext ctx) async => Pass({'room': incoming});

  @override
  Future<Checked<void>> onMessage(ChatLine message, SocketContext ctx) async {
    final line = ChatLine('${ctx.identity?.subject} in ${ctx.data['room']}: ${message.text}');
    ctx.effects.send(chatLines, ctx.connectionId, line);
    return Checked.ok;
  }
}
