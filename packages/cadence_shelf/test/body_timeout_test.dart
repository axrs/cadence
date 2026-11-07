import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_shelf/cadence_shelf.dart';
import 'package:test/test.dart';

/// The handler of the test. The engine answers `408` before the handler, so it does not run.
final class BodyTimeoutTest extends ActionHandler<Object?> {
  /// Makes the handler.
  const BodyTimeoutTest();

  @override
  Future<Reply> handle(Object? incoming, RequestContext ctx) async => const Reply.noContent();
}

Checked<Object?> _readNothing(RequestReader r) => r.build(() => null);

/// An app with `POST /notes`, and a `bodyIdle` of 200 milliseconds.
App<Object?, Object?> _app() => App.build<Object?, Object?>(
  routes: [
    Route.of(
      const Endpoint.post(
        '/notes',
        name: 'AddNote',
        incoming: RequestContract(name: 'IncomingNote', read: _readNothing, body: .required),
        authentication: .none,
        idempotency: Idempotency.notApplicable(reason: 'a test'),
        responses: {204: ResponseSpec.empty()},
      ),
      (_) => const BodyTimeoutTest(),
    ),
  ],
  root: null,
  security: const SecurityPolicy.strict(
    limits: RequestLimits.standard(timeouts: Timeouts(bodyIdle: Duration(milliseconds: 200))),
  ),
  observability: const Observability(logs: LogPolicy(outputs: [])),
).valueOrNull!;

/// Sends the headers of a `POST` to [path] with a body of 100 bytes, then only [sent] of the body. Then the client stops and
/// reads the response. Gives the response as text and the time until it came.
Future<(String, Duration)> stall(int port, String sent, {String path = '/notes'}) async {
  final socket = await Socket.connect(InternetAddress.loopbackIPv4, port);
  final watch = Stopwatch()..start();
  socket.write(
    'POST $path HTTP/1.1\r\nhost: localhost\r\ncontent-type: application/json\r\ncontent-length: 100\r\n\r\n$sent',
  );
  await socket.flush();
  final text = await utf8.decodeStream(socket).timeout(const Duration(seconds: 10));
  socket.destroy();
  return (text, watch.elapsed);
}

void main() {
  test('a client that stops in the body gets 408 and a closed connection, not a wait', () async {
    final app = _app();
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    final handler = toShelf(app);
    final subscription = server.listen((request) => handleHttpRequest(request, handler));
    addTearDown(subscription.cancel);

    final (text, elapsed) = await stall(server.port, '{"text":');
    expect(text, startsWith('HTTP/1.1 408'));
    expect(text.toLowerCase(), contains('connection: close'));
    expect(text, contains('cadence.request_timed_out'));
    // The socket stream ends, so the server closed the connection. The time is the idle time, not the request time.
    expect(elapsed, lessThan(const Duration(seconds: 5)));
  });

  test('a request that the engine does not read, with no body, gets its response after bodyIdle', () async {
    final app = _app();
    expect(app.unreadBodyWait, const Duration(milliseconds: 200));
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    final handler = toShelf(app);
    final subscription = server.listen(
      (request) => handleHttpRequest(request, handler, unreadWait: app.unreadBodyWait),
    );
    addTearDown(subscription.cancel);

    final (text, elapsed) = await stall(server.port, '', path: '/missing');
    expect(text, startsWith('HTTP/1.1 404'));
    expect(text.toLowerCase(), contains('connection: close'));
    expect(elapsed, lessThan(const Duration(seconds: 5)));
  });
}
