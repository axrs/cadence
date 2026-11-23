import 'dart:io';

import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_io/cadence_io.dart';
import 'package:test/test.dart';

void main() {
  group('bindAddress', () {
    test('localhost is the IPv4 loopback address', () async {
      expect((await bindAddress('localhost')).valueOrNull, InternetAddress.loopbackIPv4);
    });

    test('an InternetAddress and an address as text stay the same', () async {
      expect((await bindAddress(InternetAddress.anyIPv4)).valueOrNull, InternetAddress.anyIPv4);
      expect((await bindAddress('0.0.0.0')).valueOrNull, InternetAddress.anyIPv4);
      expect((await bindAddress('::1')).valueOrNull, InternetAddress.loopbackIPv6);
    });

    test('a name that does not resolve gives a Fail with Unavailable, and does not throw', () async {
      final issue = (await bindAddress('no-such-host.invalid')).issuesOrNull!.single;
      expect(issue.kind, isA<Unavailable>());
      expect(issue.describe(), contains('no-such-host.invalid'));
    });

    test('a host that is not a String or an InternetAddress gives a Fail with Unavailable', () async {
      expect((await bindAddress(8080)).issuesOrNull!.single.kind, isA<Unavailable>());
    });
  });

  group('bindServer', () {
    test('binds localhost on 127.0.0.1', () async {
      final socket = (await bindServer('localhost', 0)).valueOrNull!;
      addTearDown(socket.close);
      expect(socket.address, InternetAddress.loopbackIPv4);
    });

    test('a port that does not open gives a Fail with Unavailable', () async {
      final taken = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(taken.close);
      final issue = (await bindServer('localhost', taken.port)).issuesOrNull!.single;
      expect(issue.kind, isA<Unavailable>());
      expect(issue.describe(), contains('The port does not open'));
    });
  });

  group('bindPorts', () {
    test('opens the port and the admin port on the same address', () async {
      final (main, admin) = (await bindPorts('localhost', port: 0, adminPort: 0, errors: StringBuffer())).valueOrNull!;
      addTearDown(main.close);
      addTearDown(() => admin?.close());
      expect((main.address, admin?.address), (InternetAddress.loopbackIPv4, InternetAddress.loopbackIPv4));
    });

    test('if the admin port does not open, writes the reason and gives a Fail', () async {
      final taken = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(taken.close);
      final errors = StringBuffer();
      final bound = await bindPorts('localhost', port: 0, adminPort: taken.port, errors: errors);
      expect(bound.issuesOrNull!.single.kind, isA<Unavailable>());
      expect(errors.toString(), contains('The admin server did not open localhost:${taken.port}'));
    });
  });

  group('serverUrl', () {
    test('gives the bound address as the host', () {
      expect(serverUrl(InternetAddress.loopbackIPv4, 8080).toString(), 'http://127.0.0.1:8080');
      expect(serverUrl(InternetAddress.loopbackIPv6, 8080).toString(), 'http://[::1]:8080');
    });
  });
}
