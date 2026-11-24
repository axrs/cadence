/// The group of the graceful stop in the conformance suite of the servers.
library;

import 'dart:async';
import 'dart:io';

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_io/cadence_io.dart';
import 'package:matcher/expect.dart';
import 'package:test_api/scaffolding.dart' show group, test;

import 'server_under_test.dart';

/// Adds the group of the graceful stop for the servers that [underTest] makes.
void runStopGroup(ServerUnderTest Function() underTest) => group('graceful stop', () {
  _drains(underTest);
  _requestDeadline(underTest);
  _afterResponseDeadline(underTest);
  _noWork(underTest);
  _signalLines(underTest);
  _signalDeadline(underTest);
});

void _drains(ServerUnderTest Function() underTest) =>
    test('stop lets the open request finish, drains the after-response work, then closes', () async {
      final gates = _Gates();
      final (server, port) = await startedForTest(underTest, _slowApp(gates));
      final status = _statusOf(port);
      await gates.started.future;
      expect(server.running.openRequests, 1);
      final stopped = server.running.stop();
      gates.request.complete();
      expect(await status, 204);
      expect(gates.log, isEmpty);
      gates.afterResponse.complete();
      expect(await stopped, isTrue);
      expect(gates.log, ['purged']);
      expect(server.running.openRequests, 0);
      await expectLater(_statusOf(port), throwsA(isA<SocketException>()));
    });

void _requestDeadline(ServerUnderTest Function() underTest) =>
    test('stop gives false if the request does not finish before the limit', () async {
      final gates = _Gates();
      final (server, port) = await startedForTest(underTest, _slowApp(gates));
      unawaited(_statusOf(port).then((_) {}, onError: (Object _) {}));
      await gates.started.future;
      final watch = Stopwatch()..start();
      expect(await server.running.stop(timeout: _short), isFalse);
      expect(watch.elapsed, lessThan(const Duration(seconds: 5)));
    });

void _afterResponseDeadline(ServerUnderTest Function() underTest) =>
    test('stop gives false if the after-response work does not finish before the limit', () async {
      final gates = _Gates();
      final (server, port) = await startedForTest(underTest, _slowApp(gates));
      final status = _statusOf(port);
      await gates.started.future;
      gates.request.complete();
      expect(await status, 204);
      expect(await server.running.stop(timeout: _short), isFalse);
      expect(gates.log, isEmpty);
    });

void _noWork(ServerUnderTest Function() underTest) =>
    test('stop of a server with no work gives true at once', () async {
      final (server, _) = await startedForTest(underTest, _slowApp(_Gates()));
      expect(await server.running.stop(), isTrue);
    });

void _signalLines(ServerUnderTest Function() underTest) =>
    test('stopOnSignal writes the open work, stops the server, and writes Stopped.', () async {
      final gates = _Gates();
      final (server, port) = await startedForTest(underTest, _slowApp(gates));
      final status = _statusOf(port);
      await gates.started.future;
      final (out, err) = (StringBuffer(), StringBuffer());
      final stopped = stopOnSignal(server.running, ProcessSignal.sigterm, out: out, err: err);
      gates
        ..request.complete()
        ..afterResponse.complete();
      expect(await stopped, isTrue);
      expect(await status, 204);
      expect('$out', 'Stopping on SIGTERM: 1 open requests, 0 after-response works.\nStopped.\n');
      expect('$err', isEmpty);
    });

void _signalDeadline(ServerUnderTest Function() underTest) =>
    test('stopOnSignal writes to err if the work does not finish before the limit', () async {
      final gates = _Gates();
      final (server, port) = await startedForTest(underTest, _slowApp(gates));
      unawaited(_statusOf(port).then((_) {}, onError: (Object _) {}));
      await gates.started.future;
      final (out, err) = (StringBuffer(), StringBuffer());
      expect(await stopOnSignal(server.running, ProcessSignal.sigterm, timeout: _short, out: out, err: err), isFalse);
      expect('$err', 'The server stopped work that did not finish in $_short.\n');
      expect('$out', endsWith('Stopped.\n'));
    });

/// The limit of a stop that does not wait for the open work.
const _short = Duration(milliseconds: 100);

/// The effect that the handler of `GET /slow` records.
final class _Purged {
  const _Purged();
}

/// The gates that a test opens: one for the request, one for the after-response work.
final class _Gates {
  final started = Completer<void>();
  final request = Completer<void>();
  final afterResponse = Completer<void>();
  final log = <String>[];
}

/// The handler of `GET /slow`. It waits for the gate of the request, records `_Purged`, and gives `204`.
final class _SlowHandler extends ActionHandler<Object?> {
  const _SlowHandler(this.gates);

  final _Gates gates;

  @override
  Future<Reply> handle(Object? incoming, RequestContext ctx) async {
    gates.started.complete();
    await gates.request.future;
    ctx.effects.record(const _Purged());
    return const Reply.noContent();
  }
}

Checked<Object?> _readNothing(RequestReader r) => r.build(() => null);

const _slow = Endpoint.get(
  '/slow',
  name: 'Slow',
  incoming: RequestContract(name: 'IncomingSlow', read: _readNothing),
  authentication: .none,
  responses: {},
);

/// An app with `GET /slow`. The after-response work of `_Purged` waits for the gate of the after-response work.
App<Object?, Object?> _slowApp(_Gates gates) => App.build<Object?, Object?>(
  routes: [Route.of(_slow, (_) => _SlowHandler(gates))],
  root: null,
  work: const UnitOfWork.none(reason: 'a test of the stop'),
  effects: EffectHandling(
    registry: EffectRegistry([
      EffectRoute.afterCommit<_Purged, Object?>(
        handle: (_, _, _) async {
          await gates.afterResponse.future;
          gates.log.add('purged');
          return Checked.ok;
        },
      ),
    ]),
  ),
  observability: Observability(logs: LogPolicy.json(write: (_) {}, summary: false)),
).valueOrNull!;

/// Sends `GET /slow` to [port] of the loopback address, and gives the status of the response.
Future<int> _statusOf(int port) async {
  final client = HttpClient();
  try {
    return (await (await client.get(InternetAddress.loopbackIPv4.address, port, '/slow')).close()).statusCode;
  } finally {
    client.close(force: true);
  }
}
