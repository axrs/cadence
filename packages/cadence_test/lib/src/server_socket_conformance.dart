/// The group of the WebSockets at a graceful stop, in the conformance suite of the servers.
library;

import 'dart:async';
import 'dart:io';

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:matcher/expect.dart';
import 'package:test_api/scaffolding.dart' show group, test;

import 'server_under_test.dart';

/// Adds the group of the WebSockets at a graceful stop for the servers that [underTest] makes.
void runSocketStopGroup(ServerUnderTest Function() underTest) => group('sockets', () {
  _waitsForClose(underTest);
  _closeDeadline(underTest);
});

void _waitsForClose(ServerUnderTest Function() underTest) =>
    test('stop closes an open socket with 1001, and waits for onClose', () async {
      final talk = _Talk();
      final (server, port) = await startedForTest(underTest, _talkApp(talk));
      final (client, ended) = await _connect(port);
      final stopped = server.running.stop();
      await talk.closing.future;
      expect(talk.log, isEmpty);
      talk.gate.complete();
      expect(await stopped, isTrue);
      expect(talk.log, ['closed']);
      await ended;
      expect(client.closeCode, WebSocketStatus.goingAway);
    });

void _closeDeadline(ServerUnderTest Function() underTest) =>
    test('stop gives false if onClose does not finish before the limit', () async {
      final talk = _Talk();
      final (server, port) = await startedForTest(underTest, _talkApp(talk));
      await _connect(port);
      expect(await server.running.stop(timeout: const Duration(milliseconds: 500)), isFalse);
      expect(talk.log, isEmpty);
    });

/// Opens the socket of [_talkApp] on [port], and reads it. A client that does not read does not answer the close.
///
/// Gives the socket, and a future that completes when the server closed it.
Future<(WebSocket, Future<void>)> _connect(int port) async {
  final socket = await WebSocket.connect('ws://${InternetAddress.loopbackIPv4.address}:$port/talk');
  return (socket, socket.drain<void>());
}

/// The handler of the socket `/talk`. Its close waits for the [gate], then writes to the [log].
final class _Talk extends SocketHandler<Object?, Object?, Object?> {
  final closing = Completer<void>();
  final gate = Completer<void>();
  final log = <String>[];

  @override
  Future<Checked<Map<String, Object?>>> onOpen(Object? incoming, RequestContext ctx) async => const Pass({});

  @override
  Future<Checked<void>> onMessage(Object? message, SocketContext ctx) async => Checked.ok;

  @override
  Future<Checked<void>> onClose(SocketContext ctx) async {
    closing.complete();
    await gate.future;
    log.add('closed');
    return Checked.ok;
  }
}

Checked<Object?> _readNothing(RequestReader r) => r.build(() => null);

Checked<Object?> _readEmpty(ObjectReader f) => f.build(() => null);

Object? _emptyData(Object? value) => const <String, Object?>{};

const _message = Contract<Object?>(name: 'Talk', schema: ObjectRule(_readEmpty), toData: _emptyData);

const _talk = Endpoint<Object?>.socket(
  '/talk',
  name: 'Talk',
  incoming: RequestContract(name: 'IncomingTalk', read: _readNothing),
  messages: SocketMessages<Object?, Object?>(incoming: _message, outgoing: _message),
  authentication: .none,
);

App<Object?, Object?> _talkApp(_Talk talk) => App.build<Object?, Object?>(
  routes: [Route.of(_talk, (_) => talk)],
  root: null,
  work: const UnitOfWork.none(reason: 'a test of the stop'),
  sockets: Sockets(store: InMemoryConnectionStore(), sender: LocalSockets()),
  observability: Observability(logs: LogPolicy.json(write: (_) {}, summary: false)),
).valueOrNull!;
