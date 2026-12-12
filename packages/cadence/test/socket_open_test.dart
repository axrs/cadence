import 'dart:convert';

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:test/test.dart';

/// A chat message: one text.
final class ChatText {
  const ChatText(this.text);
  final String text;

  static const contract = Contract<ChatText>(name: 'ChatText', schema: ObjectRule(_read), toData: _toData);

  static Checked<ChatText> _read(ObjectReader f) {
    final text = f.required('text', const TextRule());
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
final class ChatHandler extends SocketHandler<String, ChatText, ChatText> {
  const ChatHandler();

  @override
  Future<Checked<Map<String, Object?>>> onOpen(String incoming, RequestContext ctx) async =>
      incoming == 'closed' ? Fail(Issues.single(const Forbidden())) : Pass({'room': incoming});
}

App<Object?, Object?> chatApp({ConnectionStore? store, List<Route<Object?, Object?>>? routes}) =>
    App.build<Object?, Object?>(
      routes: routes ?? [Route.of(chat, (deps) => const ChatHandler())],
      root: null,
      work: const UnitOfWork.none(reason: 'a test'),
      authenticator: const HeaderAuth(),
      sockets: Sockets(store: store ?? InMemoryConnectionStore()),
    ).valueOrNull!;

RawRequest open(String room, {String? user, bool upgrade = true, String? connectionId}) => RawRequest(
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

void main() {
  group('the open of a socket', () {
    test('an accepted open answers 101 and gives the connection', () async {
      final handled = await chatApp().handle(open('lobby', user: 'ada'));
      expect(handled.response.status, 101);
      expect(handled.socket?.endpoint, 'Chat');
      expect(handled.trace.terminalNode, Node.toContent);
    });

    test('the engine stores the connection with the identity and the Data of onOpen', () async {
      final store = InMemoryConnectionStore();
      final handled = await chatApp(store: store).handle(open('lobby', user: 'ada'));
      final stored = store.connections.single;
      expect(stored.id, handled.socket!.id);
      expect((stored.subject, stored.tenant), ('ada', 'acme'));
      expect(stored.data, {'room': 'lobby'});
      expect(stored.identity?.subject, 'ada');
    });

    test('an anonymous open of an endpoint that needs a caller is 401, and stores nothing', () async {
      final store = InMemoryConnectionStore();
      final handled = await chatApp(store: store).handle(open('lobby'));
      expect(handled.response.status, 401);
      expect(handled.socket, isNull);
      expect(store.connections, isEmpty);
    });

    test('a GET with no upgrade is 426 with UpgradeRequired', () async {
      final handled = await chatApp().handle(open('lobby', user: 'ada', upgrade: false));
      expect(handled.response.status, 426);
      expect(bodyOf(handled.response), contains('cadence.upgrade_required'));
      expect(handled.socket, isNull);
    });

    test('a Fail of onOpen gives the problem response, and stores nothing', () async {
      final store = InMemoryConnectionStore();
      final handled = await chatApp(store: store).handle(open('closed', user: 'ada'));
      expect(handled.response.status, 403);
      expect(store.connections, isEmpty);
    });

    test('the connection id of the runtime is the id of the connection', () async {
      final handled = await chatApp().handle(open('lobby', user: 'ada', connectionId: 'conn_1'));
      expect(handled.socket?.id, 'conn_1');
    });

    test('a socket endpoint implies UpgradeRequired', () {
      expect(chat.impliedIssues, contains(UpgradeRequired.info));
    });
  });

  group('the startup checks of sockets', () {
    test('a socket endpoint needs a store of the connections', () {
      final built = App.build<Object?, Object?>(
        routes: [Route.of(chat, (deps) => const ChatHandler())],
        root: null,
        work: const UnitOfWork.none(reason: 'a test'),
        authenticator: const HeaderAuth(),
      );
      expect(built.issuesOrNull!.map((issue) => issue.pointer), contains('/settings/sockets.store'));
    });

    test('a socket endpoint cannot have a handler of Route.handle', () {
      final built = App.build<Object?, Object?>(
        routes: [Route.handle(chat, (incoming, ctx, deps) async => const Reply.noContent())],
        root: null,
        work: const UnitOfWork.none(reason: 'a test'),
        authenticator: const HeaderAuth(),
        sockets: Sockets(store: InMemoryConnectionStore()),
      );
      expect(built.issuesOrNull!.single.kind, isA<Inconsistent>());
    });
  });
}
