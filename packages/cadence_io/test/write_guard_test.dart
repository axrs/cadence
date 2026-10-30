import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:cadence_io/cadence_io.dart';
import 'package:test/test.dart';

/// A body of [count] chunks of 64 KiB. The stream makes each chunk only when the server asks for it.
Stream<List<int>> _large(int count) async* {
  final chunk = Uint8List(64 * 1024);
  for (var i = 0; i < count; i++) {
    yield chunk;
  }
}

void main() {
  group('WriteGuard', () {
    test('does not stop a slow body that the client reads', () async {
      var stalls = 0;
      final guard = WriteGuard(const Duration(milliseconds: 50), () => stalls++);
      Stream<List<int>> slow() async* {
        for (var i = 0; i < 3; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 120));
          yield [i];
        }
      }

      expect(await guard.stream(slow()).toList(), [
        [0],
        [1],
        [2],
      ]);
      expect(stalls, 0);
    });

    test('calls the function one time for a pause longer than the limit', () async {
      var stalls = 0;
      final guard = WriteGuard(const Duration(milliseconds: 50), () => stalls++);
      final subscription =
          guard
              .stream(
                Stream.fromIterable([
                  [1],
                  [2],
                ]),
              )
              .listen(null)
            ..pause();
      await Future<void>.delayed(const Duration(milliseconds: 200));
      expect(stalls, 1);
      await subscription.cancel();
    });

    test('a function that throws does not stop the guard', () {
      final guard = WriteGuard(.zero, () => throw StateError('closed'));
      expect(guard.stall, returnsNormally);
    });
  });

  group('WriteGuard on a real socket', () {
    late TrackedServerSocket sockets;
    late HttpServer server;
    late Completer<Duration> written;

    setUp(() async {
      sockets = TrackedServerSocket(await ServerSocket.bind(InternetAddress.loopbackIPv4, 0));
      server = HttpServer.listenOn(sockets);
      written = Completer();
      Future<void> answer(HttpRequest request) async {
        final watch = Stopwatch()..start();
        final info = request.connectionInfo!;
        final guard = WriteGuard(
          const Duration(milliseconds: 300),
          () => sockets.destroy(info.remoteAddress.address, info.remotePort),
        );
        try {
          await request.response.addStream(guard.stream(_large(2048)));
          await request.response.close();
        } on Object {
          // The guard closed the connection.
        }
        written.complete(watch.elapsed);
      }

      final requests = server.listen((request) => unawaited(answer(request)));
      addTearDown(requests.cancel);
    });

    tearDown(() => server.close(force: true));

    test('closes the connection of a client that does not read', () async {
      final client = await Socket.connect(InternetAddress.loopbackIPv4, server.port);
      addTearDown(client.destroy);
      client.write('GET / HTTP/1.1\r\nhost: localhost\r\n\r\n');
      await client.flush();
      // The client does not read. The server waits for the client, then the guard stops the response.
      final elapsed = await written.future.timeout(const Duration(seconds: 10));
      expect(elapsed, lessThan(const Duration(seconds: 5)));
      expect(sockets.openCount, 0);
    });

    test('does not stop a client that reads', () async {
      final client = HttpClient();
      addTearDown(client.close);
      final response = await (await client.get('127.0.0.1', server.port, '/')).close();
      var length = 0;
      await for (final chunk in response) {
        length += chunk.length;
      }
      expect(length, 2048 * 64 * 1024);
    });
  });
}
