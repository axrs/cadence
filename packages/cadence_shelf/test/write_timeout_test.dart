import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:cadence/cadence.dart' as cadence;
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_shelf/cadence_shelf.dart';
import 'package:test/test.dart';

/// The handler of the test. It gives a large body, which the stream makes only when the server asks for it.
final class WriteTimeoutTest extends cadence.ActionHandler<Object?> {
  /// Makes the handler.
  const WriteTimeoutTest();

  /// The number of chunks of 64 KiB in the body: 1 GiB. A client that reads all of it needs a long time.
  static const chunks = 16 * 1024;

  @override
  Future<cadence.Reply> handle(Object? incoming, cadence.RequestContext ctx) async => cadence.Reply.ok(
    cadence.RawPayload(cadence.EncodedBody.stream(_large(), contentType: 'application/octet-stream')),
  );

  static Stream<List<int>> _large() async* {
    final chunk = Uint8List(64 * 1024);
    for (var i = 0; i < chunks; i++) {
      yield chunk;
    }
  }
}

Checked<Object?> _readNothing(RequestReader r) => r.build(() => null);

/// An app with `GET /large`, and a `write` time of 300 milliseconds.
cadence.App<Object?, Object?> _app() => cadence.App.build<Object?, Object?>(
  routes: [
    cadence.Route.of(
      const Endpoint.get(
        '/large',
        name: 'GetLarge',
        incoming: RequestContract(name: 'IncomingLarge', read: _readNothing),
        authentication: .none,
        responses: {200: ResponseSpec.empty()},
        timeouts: Timeouts(write: Duration(milliseconds: 300)),
      ),
      (_) => const WriteTimeoutTest(),
    ),
  ],
  root: null,
  observability: const cadence.Observability(logs: cadence.LogPolicy(outputs: [])),
).valueOrNull!;

/// Sends `GET /large`, and does not read for 2 seconds. Then reads the rest, and gives the number of bytes.
Future<int> readLate(int port) async {
  final socket = await Socket.connect(InternetAddress.loopbackIPv4, port);
  socket.write('GET /large HTTP/1.1\r\nhost: localhost\r\n\r\n');
  await socket.flush();
  final done = Completer<int>();
  var length = 0;
  final subscription = socket.listen(
    (chunk) => length += chunk.length,
    onError: (Object _) => done.isCompleted ? null : done.complete(length),
    onDone: () => done.isCompleted ? null : done.complete(length),
  )..pause();
  await Future<void>.delayed(const Duration(seconds: 2));
  subscription.resume();
  final result = await done.future.timeout(const Duration(seconds: 10));
  await subscription.cancel();
  socket.destroy();
  return result;
}

void main() {
  test('closes the connection of a client that does not read the response', () async {
    final app = _app();
    final server = (await startShelf(
      () async => Pass(app),
      host: InternetAddress.loopbackIPv4,
      port: 0,
      out: StringBuffer(),
    )).valueOrNull!;
    addTearDown(server.stop);

    final length = await readLate(server.url.port);
    // The server closed the connection after the write time, so the client did not get the whole body.
    expect(length, lessThan(WriteTimeoutTest.chunks * 64 * 1024));
  });
}
