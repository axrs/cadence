import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:cadence/cadence.dart' as cadence;
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_shelf/cadence_shelf.dart';
import 'package:test/test.dart';

/// The handler of the test. It gives `204`.
final class IdleTimeoutTest extends cadence.ActionHandler<Object?> {
  /// Makes the handler.
  const IdleTimeoutTest();

  @override
  Future<cadence.Reply> handle(Object? incoming, cadence.RequestContext ctx) async => const cadence.Reply.noContent();
}

Checked<Object?> _readNothing(RequestReader r) => r.build(() => null);

/// An app with `GET /ping`.
cadence.App<Object?, Object?> _app() => cadence.App.build<Object?, Object?>(
  routes: [
    cadence.Route.of(
      const Endpoint.get(
        '/ping',
        name: 'Ping',
        incoming: RequestContract(name: 'IncomingPing', read: _readNothing),
        authentication: .none,
        responses: {204: ResponseSpec.empty()},
      ),
      (_) => const IdleTimeoutTest(),
    ),
  ],
  root: null,
  observability: const cadence.Observability(logs: cadence.LogPolicy(outputs: [])),
).valueOrNull!;

/// Connects to [port], and sends [request] if it is not empty. Then waits until the server closes the connection.
/// Gives the text that the server sent.
Future<String> waitForClose(int port, String request) async {
  final socket = await Socket.connect(InternetAddress.loopbackIPv4, port);
  if (request.isNotEmpty) {
    socket.write(request);
    await socket.flush();
  }
  final text = await utf8.decodeStream(socket).timeout(const Duration(seconds: 10));
  socket.destroy();
  return text;
}

void main() {
  const idle = ServerTimeouts(idle: Duration(milliseconds: 200));
  late int port;

  setUp(() async {
    final app = _app();
    final server = (await startShelf(
      () async => Pass(app),
      host: InternetAddress.loopbackIPv4,
      port: 0,
      timeouts: idle,
      out: StringBuffer(),
    )).valueOrNull!;
    addTearDown(server.stop);
    port = server.url.port;
  });

  test('closes a kept-alive connection that waits for the next request', () async {
    final text = await waitForClose(port, 'GET /ping HTTP/1.1\r\nhost: localhost\r\n\r\n');
    expect(text, startsWith('HTTP/1.1 204'));
  });

  test('closes a connection that sends no request', () async {
    expect(await waitForClose(port, ''), isEmpty);
  });
}
