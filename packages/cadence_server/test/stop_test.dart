import 'dart:async';
import 'dart:io';

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_server/cadence_server.dart';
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

App<Gates, Gates> slowApp(Gates gates) => App.build<Gates, Gates>(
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
  work: const UnitOfWork.none(reason: 'a test of the stop'),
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
).valueOrNull!;

Future<ServerWorker> start(Gates gates) async =>
    (await ServerWorker.start(slowApp(gates), host: InternetAddress.loopbackIPv4, port: 0)).valueOrNull!;

Future<int> statusOf(Uri url) async {
  final client = HttpClient();
  try {
    return (await (await client.getUrl(url)).close()).statusCode;
  } finally {
    client.close(force: true);
  }
}

void main() {
  test('stop lets the open request finish, drains the after-response work, then closes', () async {
    final gates = Gates();
    final worker = await start(gates);
    final status = statusOf(worker.url.resolve('/slow'));
    await gates.started.future;
    expect(worker.openRequests, 1);
    final stopped = worker.stop();
    gates.request.complete();
    expect(await status, 204);
    expect(gates.log, isEmpty);
    gates.afterResponse.complete();
    expect(await stopped, isTrue);
    expect(gates.log, ['purged']);
    expect(worker.openRequests, 0);
    await expectLater(statusOf(worker.url.resolve('/slow')), throwsA(isA<SocketException>()));
  });

  test('stop gives false if the work does not finish before the limit', () async {
    final gates = Gates();
    final worker = await start(gates);
    unawaited(statusOf(worker.url.resolve('/slow')).then((_) {}, onError: (Object _) {}));
    await gates.started.future;
    final watch = Stopwatch()..start();
    expect(await worker.stop(timeout: const Duration(milliseconds: 100)), isFalse);
    expect(watch.elapsed, lessThan(const Duration(seconds: 5)));
  });

  test('stop gives false if the after-response work does not finish before the limit', () async {
    final gates = Gates();
    final worker = await start(gates);
    final status = statusOf(worker.url.resolve('/slow'));
    await gates.started.future;
    gates.request.complete();
    expect(await status, 204);
    expect(await worker.stop(timeout: const Duration(milliseconds: 100)), isFalse);
    expect(gates.log, isEmpty);
  });

  test('stop of a worker with no work gives true at once', () async {
    final worker = await start(Gates());
    expect(await worker.stop(), isTrue);
  });
}
