/// The samples of the guide to WebSockets.
library;

import 'package:cadence/cadence.dart';
import 'package:cadence_auth/cadence_auth.dart';
import 'package:cadence_contract/cadence_contract.dart';

/// One line of a chat.
final class ChatLine {
  /// Makes the line.
  const ChatLine(this.text);

  /// The text.
  final String text;

  /// The contract of a line.
  static const contract = Contract<ChatLine>(name: 'ChatLine', schema: ObjectRule(_read), toData: _toData);

  static Checked<ChatLine> _read(ObjectReader f) {
    final text = f.required('text', const TextRule(minLength: 1, maxLength: 200));
    return f.build(() => ChatLine(text.value));
  }

  static Object? _toData(ChatLine line) => {'text': line.text};
}

Checked<String> _readRoom(RequestReader r) {
  final room = r.path('room', const TextRule(minLength: 1, maxLength: 40));
  return r.build(() => room.value);
}

// #docregion endpoint
/// The messages of the chat: a line from the client, and a line to the client.
const chatLines = SocketMessages<ChatLine, ChatLine>(incoming: ChatLine.contract, outgoing: ChatLine.contract);

/// `GET /rooms/:room/chat` opens a chat socket. The caller must be authenticated.
const openChat = Endpoint<String>.socket(
  '/rooms/:room/chat',
  name: 'OpenChat',
  incoming: RequestContract<String>(name: 'IncomingOpenChat', read: _readRoom),
  messages: chatLines,
  authentication: .required,
);
// #enddocregion endpoint

// #docregion handler
/// Keeps the room of each open, refuses the room `staff` to a caller with no scope `staff`, and answers each
/// line.
final class ChatHandler extends SocketHandler<String, ChatLine, ChatLine> {
  /// Makes the handler.
  const ChatHandler();

  @override
  Future<Checked<Map<String, Object?>>> onOpen(String incoming, RequestContext ctx) async {
    ctx.effects.send(chatLines, ctx.connectionId!, ChatLine('welcome to $incoming'));
    return Pass({'room': incoming});
  }

  @override
  Future<Checked<void>> access(ChatLine message, SocketContext ctx) async {
    final staffOnly = ctx.data['room'] == 'staff';
    if (staffOnly && !(ctx.identity?.scopes.contains('staff') ?? false)) {
      return Fail(Issues.single(const Forbidden(permission: 'staff')));
    }
    return Checked.ok;
  }

  @override
  Future<Checked<void>> onMessage(ChatLine message, SocketContext ctx) async {
    ctx.effects.send(chatLines, ctx.connectionId, ChatLine('${ctx.identity?.subject}: ${message.text}'));
    return Checked.ok;
  }
}
// #enddocregion handler

// #docregion session
/// Refuses each message after the session of the open ended, for example after a sign-out on another device.
final class SessionChatHandler extends SocketHandler<String, ChatLine, ChatLine> {
  /// Makes the handler with the store of the sessions.
  const SessionChatHandler(this.sessions);

  /// The store of the sessions.
  final SessionStore sessions;

  @override
  Future<Checked<Map<String, Object?>>> onOpen(String incoming, RequestContext ctx) async =>
      Pass({'room': incoming, 'session': ctx.identity?.sessionHash});

  @override
  Future<Checked<void>> access(ChatLine message, SocketContext ctx) async {
    final hash = SessionHash('${ctx.data['session']}');
    return (await sessions.find(hash, now: ctx.clock.now())).andThen(
      (session) => session == null ? Fail(Issues.single(const AuthenticationRequired())) : Checked.ok,
    );
  }

  @override
  Future<Checked<void>> onMessage(ChatLine message, SocketContext ctx) async {
    ctx.effects.send(chatLines, ctx.connectionId, message);
    return Checked.ok;
  }
}
// #enddocregion session

/// Gives the subject `ada` for `Bearer tok_ada`, and `bob` with the scope `staff` for `Bearer tok_bob`.
final class ChatAuthenticator implements Authenticator<Object?> {
  /// Makes the authenticator.
  const ChatAuthenticator();

  @override
  Future<AuthOutcome> authenticate(RawRequest request, Object? deps) async => switch (request.header('authorization')) {
    'Bearer tok_ada' => const Authenticated(Identity(subject: 'ada', issuer: 'docs', kind: .user)),
    'Bearer tok_bob' => const Authenticated(Identity(subject: 'bob', issuer: 'docs', kind: .user, scopes: {'staff'})),
    _ => const Anonymous(),
  };
}

/// Builds the chat app.
Checked<App<Object?, Object?>> buildChatApp() =>
    // #docregion app
    App.build<Object?, Object?>(
      routes: [Route.of(openChat, (deps) => const ChatHandler())],
      root: null,
      work: const UnitOfWork.none(reason: 'the chat keeps no data'),
      authenticator: const ChatAuthenticator(),
      sockets: Sockets(store: InMemoryConnectionStore(), sender: LocalSockets()),
    );
// #enddocregion app

/// Builds the chat app with the [sockets], for example the sockets of API Gateway on Lambda.
Checked<App<Object?, Object?>> chatAppWith(Sockets sockets) => App.build<Object?, Object?>(
  routes: [Route.of(openChat, (deps) => const ChatHandler())],
  root: null,
  work: const UnitOfWork.none(reason: 'the chat keeps no data'),
  authenticator: const ChatAuthenticator(),
  sockets: sockets,
);
