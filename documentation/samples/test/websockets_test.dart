import 'package:cadence/cadence.dart';
import 'package:cadence_auth/cadence_auth.dart';
import 'package:cadence_doc_samples/guides/websockets.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:test/test.dart';

void main() {
  // #docregion test
  test('a line gets an answer, and a wrong line gets its issues', () async {
    final app = buildChatApp().valueOrNull!;
    final socket = await MkSocket.open(app, '/rooms/lobby/chat', headers: {'authorization': 'Bearer tok_ada'});
    expect(socket.messages, [
      {'text': 'welcome to lobby'},
    ]);

    await socket.send({'text': 'hello'});
    expect(socket.messages.last, {'text': 'ada: hello'});

    await socket.send({'words': 'hello'});
    expect(socket.errors.single['status'], 422);
  });
  // #enddocregion test

  test('a message after the end of the session is 401', () async {
    final store = InMemorySessionStore();
    final sessions = Sessions(store: store);
    final started = (await sessions.start('ada')).valueOrNull!;
    final app = App.build<Object?, Object?>(
      routes: [Route.of(openChat, (deps) => SessionChatHandler(store))],
      root: null,
      work: const UnitOfWork.none(reason: 'a test'),
      authenticator: SessionAuthenticator<Object?>(cookie: sessions.cookie, store: store),
      sockets: Sockets(store: InMemoryConnectionStore(), sender: LocalSockets()),
    ).valueOrNull!;
    final socket = await MkSocket.open(
      app,
      '/rooms/lobby/chat',
      headers: {'cookie': '${sessions.cookie.fullName}=${started.id}'},
    );
    await socket.send({'text': 'hello'});
    expect(socket.messages, [
      {'text': 'hello'},
    ]);

    expect(await store.delete(started.session.hash), isPass());
    await socket.send({'text': 'hello'});
    expect(socket.errors.single['status'], 401);
  });

  test('an anonymous open is 401', () async {
    final socket = await MkSocket.open(buildChatApp().valueOrNull!, '/rooms/lobby/chat');
    expect(socket.response.status, 401);
  });

  test('the room staff refuses a caller with no scope staff', () async {
    final app = buildChatApp().valueOrNull!;
    final ada = await MkSocket.open(app, '/rooms/staff/chat', headers: {'authorization': 'Bearer tok_ada'});
    await ada.send({'text': 'hello'});
    expect(ada.errors.single['status'], 403);
    final bob = await MkSocket.open(app, '/rooms/staff/chat', headers: {'authorization': 'Bearer tok_bob'});
    await bob.send({'text': 'hello'});
    expect(bob.messages.last, {'text': 'bob: hello'});
  });
}
