import 'dart:io';

import 'package:cadence_io/cadence_io.dart';
import 'package:test/test.dart';

void main() {
  test('the standard idle time is 60 seconds', () {
    expect(ServerTimeouts.standard.idle, const Duration(seconds: 60));
    expect(const ServerTimeouts(), ServerTimeouts.standard);
  });

  test('two values with the same idle time are equal', () {
    const a = ServerTimeouts(idle: Duration(seconds: 5));
    expect(a, const ServerTimeouts(idle: Duration(seconds: 5)));
    expect(a.hashCode, const ServerTimeouts(idle: Duration(seconds: 5)).hashCode);
    expect(a, isNot(const ServerTimeouts(idle: null)));
    expect('$a', 'ServerTimeouts(idle: 0:00:05.000000)');
  });

  test('applyTo sets the idle time of the server', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(server.close);
    const ServerTimeouts(idle: Duration(seconds: 7)).applyTo(server);
    expect(server.idleTimeout, const Duration(seconds: 7));
    const ServerTimeouts(idle: null).applyTo(server);
    expect(server.idleTimeout, isNull);
  });
}
