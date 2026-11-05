import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_relic/cadence_relic.dart';
import 'package:test/test.dart';

final class Purged {
  const Purged();
}

/// Waits for the request gate, then records `Purged`.
final class SlowHandler extends ActionHandler<Object?> {
  SlowHandler(this.gates);
  final Gates gates;

  @override
  Future<Reply> handle(Object? incoming, RequestContext ctx) async {
    gates.started.complete();
    await gates.request.future;
    ctx.effects.record(const Purged());
    return const Reply.noContent();
  }
}

/// The gates that the test opens: one for the request, one for the after-response work.
final class Gates {
  final started = Completer<void>();
  final request = Completer<void>();
  final afterResponse = Completer<void>();
  final log = <String>[];
}

Checked<Object?> readNothing(RequestReader r) => r.build(() => null);

Future<Checked<App<Gates, Gates>>> buildSlow(Gates gates) async => App.build<Gates, Gates>(
  routes: [
    const Route.of(
      Endpoint<Object?>(
        name: 'Slow',
        method: HttpMethod.get,
        path: '/slow',
        incoming: RequestContract<Object?>(name: 'IncomingSlow', read: readNothing),
        authentication: .none,
        responses: {},
      ),
      SlowHandler.new,
    ),
  ],
  root: gates,
  work: const UnitOfWork.none(reason: 'a test of the shutdown'),
  effects: EffectHandling(
    registry: EffectRegistry([
      EffectRoute.afterCommit<Purged, Gates>(
        handle: (_, _, gates) async {
          await gates.afterResponse.future;
          gates.log.add('purged');
          return Checked.ok;
        },
      ),
    ]),
  ),
  observability: Observability(logs: LogPolicy.json(write: (_) {}, summary: false)),
);

Future<RelicCadenceServer> start(Gates gates) async => (await startRelic(
  () => buildSlow(gates),
  host: InternetAddress.loopbackIPv4,
  port: 0,
  out: StringBuffer(),
)).valueOrNull!;

Future<int> statusOf(Uri url) async {
  final client = HttpClient();
  try {
    return (await (await client.getUrl(url)).close()).statusCode;
  } finally {
    client.close(force: true);
  }
}

void main() {
  test('stop waits for the open request and the after-response work, then closes', () async {
    final gates = Gates();
    final server = await start(gates);
    final status = statusOf(server.url.resolve('/slow'));
    await gates.started.future;
    expect(server.openRequests, 1);
    final stopped = server.stop();
    gates.request.complete();
    expect(await status, 204);
    expect(gates.log, isEmpty);
    gates.afterResponse.complete();
    expect(await stopped, isTrue);
    expect(gates.log, ['purged']);
    expect(server.openRequests, 0);
    await expectLater(statusOf(server.url.resolve('/slow')), throwsA(isA<SocketException>()));
  });

  test('stop gives false if the work does not finish before the limit', () async {
    final gates = Gates();
    final server = await start(gates);
    unawaited(statusOf(server.url.resolve('/slow')).then((_) {}, onError: (Object _) {}));
    await gates.started.future;
    final watch = Stopwatch()..start();
    expect(await server.stop(timeout: const Duration(milliseconds: 100)), isFalse);
    expect(watch.elapsed, lessThan(const Duration(seconds: 5)));
  });

  test('stop of a server with no work gives true at once', () async {
    final server = await start(Gates());
    expect(await server.stop(), isTrue);
  });

  test(
    'serveRelic stops on SIGTERM and exits with 0',
    () async {
      final process = await Process.start(Platform.resolvedExecutable, ['test/fixtures/serve_ok.dart']);
      addTearDown(process.kill);
      final lines = process.stdout.transform(utf8.decoder).transform(const LineSplitter()).asBroadcastStream();
      await lines.firstWhere((line) => line.startsWith('Listening on ')).timeout(const Duration(seconds: 60));
      final stopped = lines.firstWhere((line) => line == 'Stopped.');
      process.kill(.sigterm);
      await stopped.timeout(const Duration(seconds: 30));
      expect(await process.exitCode.timeout(const Duration(seconds: 30)), 0);
    },
    skip: Platform.isWindows ? 'Windows has no SIGTERM' : false,
  );
}
