import 'dart:io';

import 'package:cadence/cadence.dart';
import 'package:cadence_shelf/cadence_shelf.dart';
import 'package:shelf/shelf.dart' as shelf;
import 'package:shelf/shelf_io.dart' as shelf_io;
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

/// A request from the socket [peer] with the [headers], for the [url].
shelf.Request from(String? peer, [Map<String, Object> headers = const {}, String url = 'http://localhost/notes']) =>
    shelf.Request(
      'GET',
      Uri.parse(url),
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
      expect(const ClientIp.socket().addressOf(connectionViewOf(request)), proxy);
    });

    test('gives null if shelf does not give the connection', () {
      expect(const ClientIp.socket().addressOf(connectionViewOf(from(null))), isNull);
    });
  });

  group('ClientIp.fromForwarded', () {
    test('with one trusted hop, a spoofed X-Forwarded-For value on the left is ignored', () {
      final request = from(proxy, {'x-forwarded-for': '$spoofed, $client'});
      expect(const ClientIp.fromForwarded(trustedHops: 1).addressOf(connectionViewOf(request)), client);
    });

    test('with two trusted hops, the strategy skips the socket and the second proxy', () {
      final request = from(proxy, {'x-forwarded-for': '$spoofed, $client, 10.0.0.2'});
      expect(const ClientIp.fromForwarded(trustedHops: 2).addressOf(connectionViewOf(request)), client);
    });

    test('repeated X-Forwarded-For headers make one chain, in their sequence', () {
      final request = from(proxy, {
        'x-forwarded-for': [spoofed, client],
      });
      expect(const ClientIp.fromForwarded(trustedHops: 1).addressOf(connectionViewOf(request)), client);
    });

    test('zero trusted hops is the socket', () {
      final request = from(proxy, {'x-forwarded-for': '$spoofed, $client'});
      expect(const ClientIp.fromForwarded(trustedHops: 0).addressOf(connectionViewOf(request)), proxy);
    });

    test('a chain shorter than the trusted hops gives its first address', () {
      final request = from(proxy, {'x-forwarded-for': client});
      expect(const ClientIp.fromForwarded(trustedHops: 3).addressOf(connectionViewOf(request)), client);
    });

    test('the strategy reads only its header, and Forwarded values can have quotes, brackets and ports', () {
      final request = from(proxy, {
        'forwarded': 'for=$spoofed, for="[2001:db8::1]:4711";proto=https',
        'x-forwarded-for': client,
      });
      const forwarded = ClientIp.fromForwarded(trustedHops: 1, header: .forwarded);
      expect(const ClientIp.fromForwarded(trustedHops: 1).addressOf(connectionViewOf(request)), client);
      expect(forwarded.addressOf(connectionViewOf(request)), '2001:db8::1');
      expect(forwarded.addressOf(connectionViewOf(from(proxy, {'forwarded': 'for=$client:4711'}))), client);
    });

    test('a value that is not an IP address gives null, and does not become the address', () {
      expect(
        const ClientIp.fromForwarded(
          trustedHops: 1,
        ).addressOf(connectionViewOf(from(proxy, {'x-forwarded-for': 'evil.example'}))),
        isNull,
      );
      expect(
        const ClientIp.fromForwarded(
          trustedHops: 1,
          header: .forwarded,
        ).addressOf(connectionViewOf(from(proxy, {'forwarded': 'for=unknown'}))),
        isNull,
      );
    });

    test('toString names the strategy for the startup log', () {
      expect('${const ClientIp.fromForwarded(trustedHops: 1)}', 'ClientIp.fromForwarded(trustedHops: 1)');
      expect('${const ClientIp.socket()}', 'ClientIp.socket()');
    });
  });

  group('isHttps', () {
    const one = ClientIp.fromForwarded(trustedHops: 1);
    const two = ClientIp.fromForwarded(trustedHops: 2);
    const oneForwarded = ClientIp.fromForwarded(trustedHops: 1, header: .forwarded);

    test('a URI with https is HTTPS for each strategy', () {
      final request = from(proxy, const {}, 'https://shop.example/notes');
      expect(
        (const ClientIp.socket().isHttps(connectionViewOf(request)), one.isHttps(connectionViewOf(request))),
        (true, true),
      );
    });

    test('ClientIp.socket and zero trusted hops ignore the forwarded protocol', () {
      final request = from(proxy, {'x-forwarded-proto': 'https', 'forwarded': 'for=$client;proto=https'});
      expect(const ClientIp.socket().isHttps(connectionViewOf(request)), isFalse);
      expect(const ClientIp.fromForwarded(trustedHops: 0).isHttps(connectionViewOf(request)), isFalse);
    });

    test('one trusted hop reads the protocol that the proxy added', () {
      expect(one.isHttps(connectionViewOf(from(proxy, {'x-forwarded-proto': 'https'}))), isTrue);
      expect(one.isHttps(connectionViewOf(from(proxy, {'x-forwarded-proto': 'HTTPS'}))), isTrue);
      expect(one.isHttps(connectionViewOf(from(proxy, {'x-forwarded-proto': 'http'}))), isFalse);
      expect(
        one.isHttps(connectionViewOf(from(proxy, {'forwarded': 'for=$client;proto=https'}))),
        isFalse,
        reason: 'not its header',
      );
      expect(oneForwarded.isHttps(connectionViewOf(from(proxy, {'forwarded': 'for=$client;proto=https'}))), isTrue);
      expect(oneForwarded.isHttps(connectionViewOf(from(proxy, {'forwarded': 'for=$client'}))), isFalse);
      expect(one.isHttps(connectionViewOf(from(proxy))), isFalse);
    });

    test('a spoofed protocol on the left is ignored', () {
      expect(one.isHttps(connectionViewOf(from(proxy, {'x-forwarded-proto': 'https, http'}))), isFalse);
      expect(
        oneForwarded.isHttps(connectionViewOf(from(proxy, {'forwarded': 'proto=https, for=$client;proto=http'}))),
        isFalse,
      );
    });

    test('two trusted hops read the protocol of the proxy farther from the server', () {
      expect(two.isHttps(connectionViewOf(from(proxy, {'x-forwarded-proto': 'http, https, http'}))), isTrue);
      expect(
        two.isHttps(connectionViewOf(from(proxy, {'x-forwarded-proto': 'https'}))),
        isTrue,
        reason: 'a shorter chain',
      );
    });

    test('each strategy reads the protocol of its own header only', () {
      final both = from(proxy, {'forwarded': 'for=$client;proto=http', 'x-forwarded-proto': 'https'});
      expect(one.isHttps(connectionViewOf(both)), isTrue);
      expect(oneForwarded.isHttps(connectionViewOf(both)), isFalse);
    });
  });

  test('fromShelf gives the URI the scheme https behind a trusted proxy that ends TLS', () {
    shelf.Request request() => from(proxy, {'x-forwarded-proto': 'https'}, 'http://shop.example/notes?a=1');
    expect(fromShelf(request()).uri, Uri.parse('http://shop.example/notes?a=1'));
    expect(
      fromShelf(request(), clientIp: const ClientIp.fromForwarded(trustedHops: 1)).uri,
      Uri.parse('https://shop.example/notes?a=1'),
    );
    final withPort = from(proxy, {'x-forwarded-proto': 'https'}, 'http://shop.example:8443/notes');
    expect(
      fromShelf(withPort, clientIp: const ClientIp.fromForwarded(trustedHops: 1)).uri,
      Uri.parse('https://shop.example:8443/notes'),
    );
  });

  test('fromShelf puts the address of the strategy in RequestMeta.clientIp', () {
    shelf.Request request() => from(proxy, {'x-forwarded-for': '$spoofed, $client'});
    expect(fromShelf(request()).meta.clientIp, proxy);
    expect(fromShelf(request(), clientIp: const ClientIp.fromForwarded(trustedHops: 1)).meta.clientIp, client);
  });

  test('over shelf_io, a client cannot give the scheme or the host with a forwarded header', () async {
    final seen = <RawRequest>[];
    Future<Uri> serveWith(ClientIp clientIp) async {
      final server = await shelf_io.serve(
        (request) {
          seen.add(fromShelf(request, clientIp: clientIp));
          return shelf.Response(204);
        },
        InternetAddress.loopbackIPv4,
        0,
      );
      addTearDown(() => server.close(force: true));
      return Uri.parse('http://127.0.0.1:${server.port}/a');
    }

    Future<void> send(Uri url) async {
      final client = HttpClient();
      try {
        final request = await client.getUrl(url);
        request.headers
          ..set('x-forwarded-proto', 'https')
          ..set('x-forwarded-host', 'evil.example');
        await (await request.close()).drain<void>();
      } finally {
        client.close(force: true);
      }
    }

    await send(await serveWith(const ClientIp.socket()));
    await send(await serveWith(const ClientIp.fromForwarded(trustedHops: 1)));
    final [socket, trusted] = seen;
    expect((socket.uri.scheme, socket.uri.host), ('http', '127.0.0.1'));
    expect((trusted.uri.scheme, trusted.uri.host), ('https', '127.0.0.1'));
  });
}
