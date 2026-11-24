import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_relic/cadence_relic.dart';
import 'package:cadence_test/cadence_test.dart';

/// Starts the app with `startRelic` on a free port.
final class RelicServerUnderTest implements ServerUnderTest {
  CadenceRelicServer? _server;

  @override
  Future<int> start(App<Object?, Object?> app, {Duration? idle}) async {
    final server = (await startRelic(
      () async => Pass<App<Object?, Object?>>(app),
      port: 0,
      timeouts: idle == null ? .standard : ServerTimeouts(idle: idle),
      out: StringBuffer(),
    )).valueOrNull!;
    _server = server;
    return server.port;
  }

  @override
  Future<void> stop() async => _server?.close();
}

void main() {
  runServerConformance('startRelic', RelicServerUnderTest.new);
}
