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
    expect(const ClientIp.socket().httpsOf(request), isFalse);
    expect(const ClientIp.socket().addressOf(view(null)), isNull);
  });

  test('ClientIp.fromForwarded skips the trusted hops, and gives the protocol of the same hop', () {
    final request = view('10.0.0.1', {
      'forwarded': ['for=198.51.100.9;proto=http, for="[2001:db8::1]:4711";proto=https'],
    });
    const strategy = ClientIp.fromForwarded(trustedHops: 1);
    expect(strategy.addressOf(request), '2001:db8::1');
    expect(strategy.httpsOf(request), isTrue);
    expect(strategy.uriFrom(request), Uri.parse('https://shop.example:443/products'));
    expect(const ClientIp.fromForwarded(trustedHops: 2).addressOf(request), '198.51.100.9');
  });
}
