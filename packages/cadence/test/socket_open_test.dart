import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:test/test.dart';

import 'support/chat_socket.dart';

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
    test('a socket endpoint needs a store of the connections and a sender', () {
      final built = App.build<Object?, Object?>(
        routes: [Route.of(chat, (deps) => ChatHandler())],
        root: null,
        work: const UnitOfWork.none(reason: 'a test'),
        authenticator: const HeaderAuth(),
      );
      expect(
        built.issuesOrNull!.map((issue) => issue.pointer),
        containsAll(['/settings/sockets.store', '/settings/sockets.sender']),
      );
    });

    test('a socket endpoint cannot have a handler of Route.handle', () {
      final built = App.build<Object?, Object?>(
        routes: [Route.handle(chat, (incoming, ctx, deps) async => const Reply.noContent())],
        root: null,
        work: const UnitOfWork.none(reason: 'a test'),
        authenticator: const HeaderAuth(),
        sockets: Sockets(store: InMemoryConnectionStore(), sender: LocalSockets()),
      );
      expect(built.issuesOrNull!.single.kind, isA<Inconsistent>());
    });
  });
}
