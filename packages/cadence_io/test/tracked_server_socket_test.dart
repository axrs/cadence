import 'dart:io';

import 'package:cadence_io/cadence_io.dart';
import 'package:test/test.dart';

Future<TrackedServerSocket> _bind() async =>
    TrackedServerSocket(await ServerSocket.bind(InternetAddress.loopbackIPv4, 0));

void main() {
  group('TrackedServerSocket.closeAll', () {
    test('closes each socket', () async {
      final sockets = [await _bind(), await _bind()];
      final ports = sockets.map((socket) => socket.port).toList();
      await TrackedServerSocket.closeAll(sockets);
      await Future.forEach(ports, (port) {
        return expectLater(Socket.connect(InternetAddress.loopbackIPv4, port), throwsA(isA<SocketException>()));
      });
    });

    test('a socket that is already closed does not stop the close of the next socket', () async {
      final closed = await _bind();
      await closed.close();
      final open = await _bind();
      final port = open.port;
      await expectLater(TrackedServerSocket.closeAll([closed, open]), completes);
      await expectLater(Socket.connect(InternetAddress.loopbackIPv4, port), throwsA(isA<SocketException>()));
    });
  });

  group('WriteGuard.forPeer', () {
    test('a stall closes the connection of the peer', () async {
      final sockets = await _bind();
      addTearDown(sockets.close);
      final accepted = sockets.first;
      final client = await Socket.connect(InternetAddress.loopbackIPv4, sockets.port);
      addTearDown(client.destroy);
      await accepted;
      expect(sockets.openCount, 1);

      WriteGuard.forPeer(.zero, sockets, address: client.address.address, port: client.port).stall();

      expect(sockets.openCount, 0);
    });
  });
}
