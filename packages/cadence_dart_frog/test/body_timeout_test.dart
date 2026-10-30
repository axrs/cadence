import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:cadence/cadence.dart' as cadence;
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_dart_frog/cadence_dart_frog.dart';
import 'package:dart_frog/dart_frog.dart';
import 'package:test/test.dart';

/// The handler of the test. The engine answers `408` before the handler, so it does not run.
final class BodyTimeoutTest extends cadence.ActionHandler<Object?> {
  /// Makes the handler.
  const BodyTimeoutTest();

  @override
  Future<cadence.Reply> handle(Object? incoming, cadence.RequestContext ctx) async => const cadence.Reply.noContent();
}

Checked<Object?> _readNothing(RequestReader r) => r.build(() => null);

/// An app with `POST /notes`, and a `bodyIdle` of 200 milliseconds.
cadence.App<Object?, Object?> _app() => cadence.App.build<Object?, Object?>(
  routes: [
    cadence.Route.of(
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
  security: const cadence.SecurityPolicy.strict(
    limits: cadence.RequestLimits.standard(timeouts: Timeouts(bodyIdle: Duration(milliseconds: 200))),
  ),
  observability: const cadence.Observability(logs: cadence.LogPolicy(outputs: [])),
).valueOrNull!;

/// Sends the headers of a `POST` with a body of 100 bytes, then only [sent] of the body. Then the client stops and
/// reads the response. Gives the response as text and the time until it came.
Future<(String, Duration)> stall(int port, String sent) async {
  final socket = await Socket.connect(InternetAddress.loopbackIPv4, port);
  final watch = Stopwatch()..start();
  socket.write(
    'POST /notes HTTP/1.1\r\nhost: localhost\r\ncontent-type: application/json\r\ncontent-length: 100\r\n\r\n$sent',
  );
  await socket.flush();
  final text = await utf8.decodeStream(socket).timeout(const Duration(seconds: 10));
  socket.destroy();
  return (text, watch.elapsed);
}

void main() {
  test('a client that stops in the body gets 408 and a closed connection, not a wait', () async {
    final app = _app();
    final server = await serve(cadenceApp.use(cadenceProvider(() => Pass(app))), InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));

    final (text, elapsed) = await stall(server.port, '{"text":');
    expect(text, startsWith('HTTP/1.1 408'));
    expect(text.toLowerCase(), contains('connection: close'));
    expect(text, contains('cadence.request_timed_out'));
    // The socket stream ends, so the server closed the connection. The time is the idle time, not the request time.
    expect(elapsed, lessThan(const Duration(seconds: 5)));
  });
}
