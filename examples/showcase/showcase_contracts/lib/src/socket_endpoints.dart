/// The chat socket of the showcase.
library;

import 'package:cadence_contract/cadence_contract.dart';

/// One line of the chat: a text of 1 to 200 characters.
final class ChatLine {
  /// Makes the line.
  const ChatLine(this.text);

  /// The text.
  final String text;

  /// The contract of a line, in both directions.
  static const contract = Contract<ChatLine>(name: 'ChatLine', schema: ObjectRule(_read), toData: _toData);

  static Checked<ChatLine> _read(ObjectReader f) {
    final text = f.required('text', const TextRule(minLength: 1, maxLength: 200));
    return f.build(() => ChatLine(text.value));
  }

  static Object? _toData(ChatLine line) => {'text': line.text};
}

/// The messages of the chat: a line from the client, and a line to the client.
const chatLines = SocketMessages<ChatLine, ChatLine>(incoming: ChatLine.contract, outgoing: ChatLine.contract);

Checked<String> _readRoom(RequestReader r) {
  final room = r.path('room', const TextRule(minLength: 1, maxLength: 40));
  return r.build(() => room.value);
}

/// `GET /chat/:room` opens a chat socket in the room. The caller must be authenticated.
const openChat = Endpoint<String>.socket(
  '/chat/:room',
  name: 'OpenChat',
  incoming: RequestContract<String>(name: 'IncomingOpenChat', read: _readRoom),
  messages: chatLines,
  authentication: .required,
  description: 'Opens a chat socket in a room. Each line gets an answer with the subject and the room.',
);
