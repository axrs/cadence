import 'dart:io';

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_shelf/cadence_shelf.dart';
import 'package:cadence_test/cadence_test.dart';

/// Starts the app with `startShelf` on a free port of the loopback address.
final class ShelfServerUnderTest implements ServerUnderTest {
  ShelfServer? _server;

  @override
  Future<int> start(App<Object?, Object?> app, {Duration? idle}) async {
    final server = (await startShelf(
      () async => Pass<App<Object?, Object?>>(app),
      host: InternetAddress.loopbackIPv4,
      port: 0,
      timeouts: idle == null ? .standard : ServerTimeouts(idle: idle),
      out: StringBuffer(),
    )).valueOrNull!;
    _server = server;
    return server.port;
  }

  @override
  Future<void> stop() async => _server?.stop();
}

void main() {
  runServerConformance('startShelf', ShelfServerUnderTest.new);
}
