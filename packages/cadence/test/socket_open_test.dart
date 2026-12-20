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

    test('an adapter that cannot upgrade gives no connection id: the open gets 501, and nothing is stored', () async {
      final store = InMemoryConnectionStore();
      final handled = await chatApp(store: store).handle(open('lobby', user: 'ada', connectionId: null));
      expect(handled.response.status, 501);
      expect(handled.socket, isNull);
      expect(store.connections, isEmpty);
    });

    test('the connection id of the runtime is the id of the connection', () async {
      final handled = await chatApp().handle(open('lobby', user: 'ada', connectionId: 'conn_1'));
      expect(handled.socket?.id, 'conn_1');
    });

    test('an open over the limit of the connections is 503 with Retry-After, until a socket closes', () async {
      final sockets = LocalSockets();
      final store = InMemoryConnectionStore();
      final app = chatApp(
        store: store,
        sender: sockets,
        security: const .strict(limits: .standard(sockets: SocketLimits(connections: 1))),
      );
      Future<Handled> openAs(String id) {
        sockets.reserve(ConnectionId(id));
        return app.handle(open('lobby', user: 'ada', connectionId: id));
      }

      expect((await openAs('one')).response.status, 101);
      final refused = await openAs('two');
      expect(refused.response.status, 503);
      expect(refused.response.headers.first('retry-after'), '1');
      expect(bodyOf(refused.response), contains('cadence.unavailable'));
      expect(store.connections, hasLength(1));
      sockets
        ..detach(const ConnectionId('one'))
        ..detach(const ConnectionId('two'));
      expect((await openAs('three')).response.status, 101);
    });

    test('a socket endpoint implies UpgradeRequired', () {
      expect(chat.impliedIssues, contains(UpgradeRequired.info));
    });
  });

  group('the open of a socket from another site', () {
    App<Object?, Object?> cookieApp() => App.build<Object?, Object?>(
      routes: [Route.of(chat, (deps) => ChatHandler())],
      root: null,
      work: const UnitOfWork.none(reason: 'a test'),
      authenticator: const _CookieAuth(),
      sockets: Sockets(store: InMemoryConnectionStore(), sender: LocalSockets()),
    ).valueOrNull!;

    RawRequest from(String origin) => RawRequest(
      method: .get,
      uri: Uri.parse('http://chat.example/rooms/lobby/chat'),
      headers: open('lobby', user: 'ada').headers.set('origin', origin),
      body: RequestBody.empty(),
      meta: const RequestMeta(requestId: RequestId('req_2'), source: 'test', connectionId: 'conn_2'),
    );

    test('an open from another site is 403 if the authenticator reads cookies', () async {
      final handled = await cookieApp().handle(from('https://other.example'));
      expect(handled.response.status, 403);
      expect(bodyOf(handled.response), contains('cadence.cross_site_request'));
    });

    test('an open from the same origin passes', () async {
      final handled = await cookieApp().handle(from('http://chat.example'));
      expect(handled.response.status, 101);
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

/// Reads the subject from `x-user`, and says that it reads cookies.
final class _CookieAuth implements Authenticator<Object?>, ReadsCookies {
  const _CookieAuth();

  @override
  bool get readsCookies => true;

  @override
  Future<AuthOutcome> authenticate(RawRequest request, Object? deps) => const HeaderAuth().authenticate(request, deps);
}
