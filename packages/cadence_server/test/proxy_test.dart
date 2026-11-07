@TestOn('vm')
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:cadence_server/cadence_server.dart';
import 'package:test/test.dart';

/// Sends `GET /whoami` on a new connection to [port], and gives the local port of the connection and the body.
Future<(int, String)> whoAmI(int port) async {
  final socket = await Socket.connect(InternetAddress.loopbackIPv4, port);
  final local = socket.port;
  socket.write('GET /whoami HTTP/1.1\r\nHost: localhost\r\nConnection: close\r\n\r\n');
  final response = await utf8.decoder.bind(socket).join();
  socket.destroy();
  return (local, response.split('\r\n\r\n').last);
}

/// Sends [firstLine] and a request straight to a worker at [url], and gives what the worker answers.
Future<String> straightTo(Uri url, String firstLine) async {
  final socket = await Socket.connect(url.host, url.port);
  socket.write('$firstLine\r\nGET /whoami HTTP/1.1\r\nHost: localhost\r\nConnection: close\r\n\r\n');
  final response = await utf8.decoder.bind(socket).join().timeout(const Duration(seconds: 20));
  socket.destroy();
  return response;
}

/// Waits until [supervisor] has [count] ready workers.
Future<void> ready(Supervisor supervisor, int count) async {
  final deadline = DateTime.now().add(const Duration(seconds: 90));
  while (supervisor.urls.length < count) {
    if (DateTime.now().isAfter(deadline)) fail('The workers did not get ready.');
    await Future<void>.delayed(const Duration(milliseconds: 50));
  }
}

void main() {
  const secret = 'a-secret-of-the-test';
  late Supervisor supervisor;
  late SupervisorProxy proxy;

  setUpAll(() async {
    supervisor = Supervisor(
      workers: 2,
      spawn: (index) => Process.start(
        Platform.resolvedExecutable,
        ['test/fixtures/serve_echo.dart'],
        environment: {workerVariable: '$index', workerSecretVariable: secret},
      ),
      out: StringBuffer(),
      err: StringBuffer(),
    );
    proxy = (await SupervisorProxy.bind(
      supervisor,
      secret: secret,
      host: InternetAddress.loopbackIPv4,
      port: 0,
    )).valueOrNull!..start();
    unawaited(supervisor.run());
    await ready(supervisor, 2);
  });

  tearDownAll(() async {
    await proxy.close();
    await supervisor.stop(timeout: const Duration(seconds: 10));
  });

  test('the connections on the one public port go to each worker in turn', () async {
    final pids = <String>{};
    for (var i = 0; i < 4; i++) {
      final (_, body) = await whoAmI(proxy.port);
      pids.add(body.split(' ').first);
    }
    expect(pids, hasLength(2));
  });

  test('the worker sees the address and the port of the real client, not of the supervisor', () async {
    final (local, body) = await whoAmI(proxy.port);
    expect(body.split(' ').skip(1), ['127.0.0.1', '$local']);
  });

  test('when the worker ends a connection, the proxy closes both sockets, also if the client does not', () async {
    final socket = await Socket.connect(InternetAddress.loopbackIPv4, proxy.port);
    addTearDown(socket.destroy);
    socket.write('GET /whoami HTTP/1.1\r\nHost: localhost\r\nConnection: close\r\n\r\n');
    // Read to the end, but do not close the socket of the client.
    final response = await utf8.decoder.bind(socket).join().timeout(const Duration(seconds: 20));
    expect(response, startsWith('HTTP/1.1 200'));
    final deadline = DateTime.now().add(const Duration(seconds: 10));
    while (proxy.connections > 0 && DateTime.now().isBefore(deadline)) {
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
    expect(proxy.connections, 0);
  });

  test('a worker closes a connection with no first line, or with a wrong secret', () async {
    final worker = supervisor.urls[0]!;
    expect(await straightTo(worker, 'GET /whoami HTTP/1.1'), isEmpty);
    expect(await straightTo(worker, 'CADENCE 1 not-the-secret 203.0.113.7 4000'), isEmpty);
    expect(await straightTo(worker, 'CADENCE 1 $secret 203.0.113.7 4000'), endsWith(' 203.0.113.7 4000'));
  });
}
