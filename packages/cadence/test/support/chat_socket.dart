import 'dart:convert';

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';

/// A chat message: one text.
final class ChatText {
  const ChatText(this.text);
  final String text;

  static const contract = Contract<ChatText>(name: 'ChatText', schema: ObjectRule(_read), toData: _toData);

  static Checked<ChatText> _read(ObjectReader f) {
    final text = f.required('text', const TextRule(maxLength: 20));
    return f.build(() => ChatText(text.value));
  }

  static Object? _toData(ChatText message) => {'text': message.text};
}

const chatMessages = SocketMessages<ChatText, ChatText>(incoming: ChatText.contract, outgoing: ChatText.contract);

Checked<String> _readRoom(RequestReader r) {
  final room = r.path('room', const TextRule());
  return r.build(() => room.value);
}

const chat = Endpoint<String>.socket(
  '/rooms/:room/chat',
  name: 'Chat',
  incoming: RequestContract<String>(name: 'IncomingOpenChat', read: _readRoom),
  messages: chatMessages,
  authentication: .required,
);

/// Reads the subject from `x-user`. With no `x-user`, the caller is anonymous.
final class HeaderAuth implements Authenticator<Object?> {
  const HeaderAuth();

  @override
  Future<AuthOutcome> authenticate(RawRequest request, Object? deps) async => switch (request.header('x-user')) {
    null => const Anonymous(),
    final user => Authenticated(Identity(subject: user, issuer: 'test', kind: .user, tenant: 'acme')),
  };
}

/// Accepts each open except the room `closed`, and keeps the room.
///
/// A message answers the client with the text and the room. The text `secret` is refused by [access], the text
/// `fail` fails, the text `long` answers with a text that the `Out` contract refuses, and the text `bye` closes the
/// socket. The text `throw` throws, to test the safety net. [closed] gets the id of each close.
final class ChatHandler extends SocketHandler<String, ChatText, ChatText> {
  ChatHandler();

  final List<ConnectionId> closed = [];

  @override
  Future<Checked<Map<String, Object?>>> onOpen(String incoming, RequestContext ctx) async =>
      incoming == 'closed' ? Fail(Issues.single(const Forbidden())) : Pass({'room': incoming});

  @override
  Future<Checked<void>> access(ChatText message, SocketContext ctx) async =>
      message.text == 'secret' ? Fail(Issues.single(const Forbidden(permission: 'chat.secret'))) : Checked.ok;

  @override
  Future<Checked<void>> onMessage(ChatText message, SocketContext ctx) async {
    switch (message.text) {
      case 'fail':
        return Fail(Issues.single(const Conflict()));
      case 'throw':
        throw StateError('a test of the safety net');
      case 'long':
        ctx.effects.send(chatMessages, ctx.connectionId, const ChatText('a text with more than twenty characters'));
      case 'bye':
        ctx.effects.closeSocket(ctx.connectionId);
      default:
        ctx.effects.send(chatMessages, ctx.connectionId, ChatText('${ctx.data['room']}: ${message.text}'));
    }
    return Checked.ok;
  }

  @override
  Future<Checked<void>> onClose(SocketContext ctx) async {
    closed.add(ctx.connectionId);
    return Checked.ok;
  }
}

App<Object?, Object?> chatApp({
  ConnectionStore? store,
  SocketSender? sender,
  SocketHandler<String, ChatText, ChatText>? handler,
  SecurityPolicy security = const SecurityPolicy.strict(),
  UnitOfWork<Object?, Object?> work = const UnitOfWork.none(reason: 'a test'),
  Observability? observability,
  WorkOptions? routeWork,
  WorkOptions workDefaults = const WorkOptions(),
}) => App.build<Object?, Object?>(
  routes: [Route.of(chat, (deps) => handler ?? ChatHandler(), work: routeWork)],
  root: null,
  work: work,
  workDefaults: workDefaults,
  authenticator: const HeaderAuth(),
  security: security,
  sockets: Sockets(store: store ?? InMemoryConnectionStore(), sender: sender ?? LocalSockets()),
  observability: observability ?? Observability(logs: LogPolicy.json(write: (_) {})),
).valueOrNull!;

RawRequest open(String room, {String? user, bool upgrade = true, String? connectionId = 'conn_open'}) => RawRequest(
  method: .get,
  uri: Uri.parse('/rooms/$room/chat'),
  headers: Headers.of({
    'x-user': ?user,
    if (upgrade) ...{'upgrade': 'websocket', 'connection': 'Upgrade'},
  }),
  body: RequestBody.empty(),
  meta: RequestMeta(requestId: const RequestId('req_1'), source: 'test', connectionId: connectionId),
);

String bodyOf(RawResponse response) => utf8.decode(response.body.bytes!);
