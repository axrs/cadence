import 'dart:io';

import 'package:cadence_shelf/cadence_shelf.dart';
import 'package:shelf/shelf.dart' as shelf;
import 'package:test/test.dart';

/// The connection of a request from a peer with an address.
final class FakeConnection implements HttpConnectionInfo {
  FakeConnection(String address) : remoteAddress = InternetAddress(address);

  @override
  final InternetAddress remoteAddress;

  @override
  int get remotePort => 50000;

  @override
  int get localPort => 8080;
}

/// A request from the socket [peer] with the [headers].
shelf.Request from(String? peer, [Map<String, Object> headers = const {}]) => shelf.Request(
  'GET',
  Uri.parse('http://localhost/notes'),
  headers: headers,
  context: {'shelf.io.connection_info': ?(peer == null ? null : FakeConnection(peer))},
);

const proxy = '10.0.0.1';
const client = '203.0.113.7';
const spoofed = '6.6.6.6';

void main() {
  group('ClientIp.socket', () {
    test('gives the peer of the socket, and ignores the forwarded headers', () {
      final request = from(proxy, {'x-forwarded-for': spoofed, 'forwarded': 'for=$spoofed'});
      expect(const ClientIp.socket().resolve(request), proxy);
    });

    test('gives null if shelf does not give the connection', () {
      expect(const ClientIp.socket().resolve(from(null)), isNull);
    });
  });

  group('ClientIp.fromForwarded', () {
    test('with one trusted hop, a spoofed X-Forwarded-For value on the left is ignored', () {
      final request = from(proxy, {'x-forwarded-for': '$spoofed, $client'});
      expect(const ClientIp.fromForwarded(trustedHops: 1).resolve(request), client);
    });

    test('with two trusted hops, the strategy skips the socket and the second proxy', () {
      final request = from(proxy, {'x-forwarded-for': '$spoofed, $client, 10.0.0.2'});
      expect(const ClientIp.fromForwarded(trustedHops: 2).resolve(request), client);
    });

    test('repeated X-Forwarded-For headers make one chain, in their sequence', () {
      final request = from(proxy, {
        'x-forwarded-for': [spoofed, client],
      });
      expect(const ClientIp.fromForwarded(trustedHops: 1).resolve(request), client);
    });

    test('zero trusted hops is the socket', () {
      final request = from(proxy, {'x-forwarded-for': '$spoofed, $client'});
      expect(const ClientIp.fromForwarded(trustedHops: 0).resolve(request), proxy);
    });

    test('a chain shorter than the trusted hops gives its first address', () {
      final request = from(proxy, {'x-forwarded-for': client});
      expect(const ClientIp.fromForwarded(trustedHops: 3).resolve(request), client);
    });

    test('Forwarded has priority over X-Forwarded-For, and its values can have quotes, brackets and ports', () {
      final request = from(proxy, {
        'forwarded': 'for=$spoofed, for="[2001:db8::1]:4711";proto=https',
        'x-forwarded-for': client,
      });
      expect(const ClientIp.fromForwarded(trustedHops: 1).resolve(request), '2001:db8::1');
      expect(
        const ClientIp.fromForwarded(trustedHops: 1).resolve(from(proxy, {'forwarded': 'for=$client:4711'})),
        client,
      );
    });

    test('a value that is not an IP address gives null, and does not become the address', () {
      expect(
        const ClientIp.fromForwarded(trustedHops: 1).resolve(from(proxy, {'x-forwarded-for': 'evil.example'})),
        isNull,
      );
      expect(
        const ClientIp.fromForwarded(trustedHops: 1).resolve(from(proxy, {'forwarded': 'for=unknown'})),
        isNull,
      );
    });

    test('toString names the strategy for the startup log', () {
      expect('${const ClientIp.fromForwarded(trustedHops: 1)}', 'ClientIp.fromForwarded(trustedHops: 1)');
      expect('${const ClientIp.socket()}', 'ClientIp.socket()');
    });
  });

  test('fromShelf puts the address of the strategy in RequestMeta.clientIp', () {
    shelf.Request request() => from(proxy, {'x-forwarded-for': '$spoofed, $client'});
    expect(fromShelf(request()).meta.clientIp, proxy);
    expect(fromShelf(request(), clientIp: const ClientIp.fromForwarded(trustedHops: 1)).meta.clientIp, client);
  });
}
