import 'package:cadence_io/cadence_io.dart';
import 'package:test/test.dart';

void main() {
  ConnectionView view(String? socket, [Map<String, List<String>> headers = const {}]) =>
      ConnectionView(requestedUri: Uri.parse('http://shop.example/products'), headers: headers, socketAddress: socket);

  test('ClientIp.socket uses the address of the socket and trusts no header', () {
    final request = view('10.0.0.1', {
      'x-forwarded-for': ['203.0.113.7'],
      'x-forwarded-proto': ['https'],
    });
    expect(const ClientIp.socket().addressOf(request), '10.0.0.1');
    expect(const ClientIp.socket().isHttps(request), isFalse);
    expect(const ClientIp.socket().addressOf(view(null)), isNull);
  });

  test('ClientIp.fromForwarded skips the trusted hops, and gives the protocol of the same hop', () {
    final request = view('10.0.0.1', {
      'forwarded': ['for=198.51.100.9;proto=http, for="[2001:db8::1]:4711";proto=https'],
    });
    const strategy = ClientIp.fromForwarded(trustedHops: 1, header: .forwarded);
    expect(strategy.addressOf(request), '2001:db8::1');
    expect(strategy.isHttps(request), isTrue);
    expect(strategy.uriOf(request), Uri.parse('https://shop.example:443/products'));
    expect(const ClientIp.fromForwarded(trustedHops: 2, header: .forwarded).addressOf(request), '198.51.100.9');
  });

  test('ClientIp.fromForwarded reads X-Forwarded-For by default', () {
    final request = view('10.0.0.1', {
      'x-forwarded-for': ['198.51.100.9, 203.0.113.7'],
      'x-forwarded-proto': ['http, https'],
    });
    const strategy = ClientIp.fromForwarded(trustedHops: 1);
    expect(strategy.addressOf(request), '203.0.113.7');
    expect(strategy.isHttps(request), isTrue);
    expect(strategy.toString(), 'ClientIp.fromForwarded(trustedHops: 1)');
  });

  test('a Forwarded header of the client does not change the address behind a proxy of X-Forwarded-For', () {
    // An AWS load balancer adds the address of its peer to X-Forwarded-For, and passes Forwarded unchanged.
    final request = view('10.0.0.1', {
      'forwarded': ['for=6.6.6.6;proto=https'],
      'x-forwarded-for': ['203.0.113.7'],
      'x-forwarded-proto': ['http'],
    });
    const strategy = ClientIp.fromForwarded(trustedHops: 1);
    expect(strategy.addressOf(request), '203.0.113.7');
    expect(strategy.isHttps(request), isFalse);
    final hidden = view('10.0.0.1', {
      'forwarded': ['for=unknown'],
      'x-forwarded-for': ['203.0.113.7'],
    });
    expect(strategy.addressOf(hidden), '203.0.113.7');
  });

  test('with ForwardedHeader.forwarded, X-Forwarded-For of the client does not change the address', () {
    final request = view('10.0.0.1', {
      'forwarded': ['for=203.0.113.7;proto=http'],
      'x-forwarded-for': ['6.6.6.6'],
      'x-forwarded-proto': ['https'],
    });
    const strategy = ClientIp.fromForwarded(trustedHops: 1, header: .forwarded);
    expect(strategy.addressOf(request), '203.0.113.7');
    expect(strategy.isHttps(request), isFalse);
    final noForwarded = view('10.0.0.1', {
      'x-forwarded-for': ['6.6.6.6'],
    });
    expect(strategy.addressOf(noForwarded), '10.0.0.1');
  });

  test('connectionUri takes no scheme and no host from a forwarded header', () {
    final spoofed = Uri.parse('https://evil.example/a?b=1');
    final headers = {
      'host': ['shop.example:8080'],
      'x-forwarded-proto': ['https'],
      'x-forwarded-host': ['evil.example'],
    };
    expect(connectionUri(spoofed, headers), Uri.parse('http://shop.example:8080/a?b=1'));
    expect(connectionUri(spoofed, headers, secure: true).scheme, 'https');
    final direct = Uri.parse('https://shop.example/a');
    expect(connectionUri(direct, const {}), direct);
  });

  test('connectionUri takes no host from X-Forwarded-Host when the request has no Host header', () {
    final spoofed = Uri.parse('http://evil.example:8443/hello?a=1');
    final headers = {
      'x-forwarded-host': ['evil.example:8443'],
    };
    expect(connectionUri(spoofed, headers), Uri.parse('http://localhost/hello?a=1'));
    expect(
      connectionUri(spoofed, {
        ...headers,
        'host': ['bad host'],
      }).host,
      'localhost',
    );
  });

  test('unsafeUriHeaderOf gives no header for a host, a forwarded host and a protocol that are safe', () {
    expect(
      unsafeUriHeaderOf(const {
        'host': ['shop.example:8080'],
        'x-forwarded-host': ['[::1]:443', 'api.shop.example'],
        'x-forwarded-proto': ['https'],
      }),
      isNull,
    );
    expect(unsafeUriHeaderOf(const {}), isNull);
  });

  for (final (name, value) in [
    ('x-forwarded-host', 'x/_admin/ping?'),
    ('x-forwarded-host', 'x#a'),
    ('x-forwarded-host', 'user@x'),
    ('x-forwarded-host', '[x'),
    ('host', 'localhost/_admin/ping?'),
    ('host', 'a b'),
    ('host', 'a:b:c'),
    ('x-forwarded-proto', 'http://x/_admin/ping?'),
    ('x-forwarded-proto', '1x'),
    ('x-forwarded-proto', 'https, http'),
  ]) {
    test('unsafeUriHeaderOf names $name with "$value", which can change the URI of dart:io', () {
      expect(
        unsafeUriHeaderOf({
          name: [value],
        }),
        name,
      );
    });
  }
}
