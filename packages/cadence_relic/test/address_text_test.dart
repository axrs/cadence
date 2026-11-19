import 'package:cadence_relic/cadence_relic.dart';
import 'package:relic/relic.dart' as relic;
import 'package:test/test.dart';

void main() {
  test('addressText gives the form of dart:io, also for an IPv4 address mapped to IPv6', () {
    expect(addressText(relic.IPAddress.parse('::ffff:102:304')), '::ffff:1.2.3.4');
    expect(addressText(relic.IPAddress.parse('127.0.0.1')), '127.0.0.1');
    expect(addressText(relic.IPAddress.parse('::1')), '::1');
    expect(addressText(relic.IPAddress.parse('2001:db8::1')), '2001:db8::1');
  });
}
