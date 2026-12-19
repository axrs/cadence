/// The conformance suite of the servers: the time limits of a connection, the graceful stop and the workers, over
/// a real socket.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:matcher/expect.dart';
import 'package:test_api/scaffolding.dart' show group, test;

import 'server_socket_conformance.dart';
import 'server_stop_conformance.dart';
import 'server_under_test.dart';
import 'server_workers_conformance.dart';

/// A group of tests of [runServerConformance].
enum ServerGroup {
  /// A client that stops in the body gets `408`, and the server closes the connection.
  bodyTimeout,

  /// The server closes a connection that waits for a request longer than the idle time.
  idleTimeout,

  /// The server closes the connection of a client that does not read the response.
  writeTimeout,

  /// The stop lets the open requests and the after-response work finish before a deadline. `stopOnSignal` writes
  /// the steps of the stop.
  stop,

  /// The stop closes the WebSockets, and waits for `SocketHandler.onClose` of each one.
  sockets,

  /// The server starts the job workers, and the stop stops them.
  jobWorkers,

  /// The server starts the outbox relay, and the stop stops it.
  relayWorker,
}

/// Runs the conformance suite of a server in a group with the [name].
///
/// The suite sends each request through a real socket to a server that [underTest] makes. It runs only the [groups]
/// that you give. The default is all the groups. If a server does not control a limit or runs no workers, do not give
/// the group.
void runServerConformance(
  String name,
  ServerUnderTest Function() underTest, {
  Set<ServerGroup> groups = const {...ServerGroup.values},
}) => group(name, () {
  _securityHeaders(underTest);
  if (groups.contains(ServerGroup.bodyTimeout)) _bodyTimeout(underTest);
  if (groups.contains(ServerGroup.idleTimeout)) _idleTimeout(underTest);
  if (groups.contains(ServerGroup.writeTimeout)) _writeTimeout(underTest);
  if (groups.contains(ServerGroup.stop)) runStopGroup(underTest);
  if (groups.contains(ServerGroup.sockets)) runSocketStopGroup(underTest);
  if (groups.contains(ServerGroup.jobWorkers)) runJobWorkersGroup(underTest);
  if (groups.contains(ServerGroup.relayWorker)) runRelayWorkerGroup(underTest);
});

/// The server sends the security headers of the app only. `dart:io` adds `x-frame-options` and `x-xss-protection` to
/// each response, if the server does not clear them.
void _securityHeaders(ServerUnderTest Function() underTest) =>
    test('a response has the security headers of the app, and not the default headers of dart:io', () async {
      final (_, port) = await startedForTest(underTest, _pingApp());

      final text = (await _waitForClose(
        port,
        'GET /ping HTTP/1.1\r\nhost: localhost\r\nconnection: close\r\n\r\n',
      )).toLowerCase();

      expect(text, startsWith('http/1.1 204'));
      expect(text, contains('x-content-type-options: nosniff'));
      expect(text, isNot(contains('x-frame-options')));
      expect(text, isNot(contains('x-xss-protection')));
    });

void _bodyTimeout(ServerUnderTest Function() underTest) => group('body timeout', () {
  _stoppedBody(underTest);
  _unreadBody(underTest);
});

void _stoppedBody(ServerUnderTest Function() underTest) =>
    test('a client that stops in the body gets 408 and a closed connection, not a wait', () async {
      final (_, port) = await startedForTest(underTest, _bodyApp());

      final (text, elapsed) = await _stall(port, '{"text":');

      expect(text, startsWith('HTTP/1.1 408'));
      expect(text.toLowerCase(), contains('connection: close'));
      expect(text, contains('cadence.request_timed_out'));
      // The socket stream ends, so the server closed the connection. The time is the idle time, not the request time.
      expect(elapsed, lessThan(const Duration(seconds: 5)));
    });

void _unreadBody(ServerUnderTest Function() underTest) =>
    test('a request that the engine does not read, with no body, gets its response after bodyIdle', () async {
      final (_, port) = await startedForTest(underTest, _bodyApp());

      final (text, elapsed) = await _stall(port, '', path: '/missing');

      expect(text, startsWith('HTTP/1.1 404'));
      expect(text.toLowerCase(), contains('connection: close'));
      expect(elapsed, lessThan(const Duration(seconds: 5)));
    });

void _idleTimeout(ServerUnderTest Function() underTest) => group('idle timeout', () {
  const idle = Duration(milliseconds: 200);
  test('closes a kept-alive connection that waits for the next request', () async {
    final (_, port) = await startedForTest(underTest, _pingApp(), options: ServerStart(idle: idle));

    final text = await _waitForClose(port, 'GET /ping HTTP/1.1\r\nhost: localhost\r\n\r\n');

    expect(text, startsWith('HTTP/1.1 204'));
  });
  test('closes a connection that sends no request', () async {
    final (_, port) = await startedForTest(underTest, _pingApp(), options: ServerStart(idle: idle));

    expect(await _waitForClose(port, ''), isEmpty);
  });
});

void _writeTimeout(ServerUnderTest Function() underTest) => group('write timeout', () {
  test('closes the connection of a client that does not read the response', () async {
    final (_, port) = await startedForTest(underTest, _largeApp());

    final length = await _readLate(port);

    // The server closed the connection after the write time, so the client did not get the whole body.
    expect(length, lessThan(_LargeBody.chunks * _LargeBody.chunkSize));
  });
});

/// The handler of `POST /notes` and `GET /ping`. It gives `204`.
///
/// For `POST /notes`, the engine answers `408` before the handler, so the handler does not run.
final class _NoContent extends ActionHandler<Object?> {
  const _NoContent();

  @override
  Future<Reply> handle(Object? incoming, RequestContext ctx) async => const Reply.noContent();
}

/// The handler of `GET /large`. It gives a large body, and the stream makes each chunk only when the server asks.
final class _LargeBody extends ActionHandler<Object?> {
  const _LargeBody();

  /// The number of chunks in the body: 1 GiB. A client that reads all of it needs a long time.
  static const chunks = 16 * 1024;

  /// The size of each chunk: 64 KiB.
  static const chunkSize = 64 * 1024;

  @override
  Future<Reply> handle(Object? incoming, RequestContext ctx) async =>
      Reply.ok(RawPayload(EncodedBody.stream(_large(), contentType: 'application/octet-stream')));

  static final _chunk = Uint8List(chunkSize);

  static Stream<List<int>> _large() => .fromIterable(Iterable.generate(chunks, (_) => _chunk));
}

Checked<Object?> _readNothing(RequestReader r) => r.build(() => null);

const _addNote = Endpoint.post(
  '/notes',
  name: 'AddNote',
  incoming: RequestContract(name: 'IncomingNote', read: _readNothing, body: .required),
  authentication: .none,
  idempotency: Idempotency.notApplicable(reason: 'a test'),
  responses: {204: ResponseSpec.empty()},
);

const _ping = Endpoint.get(
  '/ping',
  name: 'Ping',
  incoming: RequestContract(name: 'IncomingPing', read: _readNothing),
  authentication: .none,
  responses: {204: ResponseSpec.empty()},
);

const _getLarge = Endpoint.get(
  '/large',
  name: 'GetLarge',
  incoming: RequestContract(name: 'IncomingLarge', read: _readNothing),
  authentication: .none,
  responses: {200: ResponseSpec.empty()},
  timeouts: Timeouts(write: Duration(milliseconds: 300)),
);

const _quiet = Observability(logs: LogPolicy(outputs: []));

/// An app with `POST /notes`, and a `bodyIdle` of 200 milliseconds.
App<Object?, Object?> _bodyApp() => App.build<Object?, Object?>(
  routes: [Route.of(_addNote, (_) => const _NoContent())],
  root: null,
  security: const SecurityPolicy.strict(
    limits: RequestLimits.standard(timeouts: Timeouts(bodyIdle: Duration(milliseconds: 200))),
  ),
  observability: _quiet,
).valueOrNull!;

/// An app with `GET /ping`.
App<Object?, Object?> _pingApp() => App.build<Object?, Object?>(
  routes: [Route.of(_ping, (_) => const _NoContent())],
  root: null,
  observability: _quiet,
).valueOrNull!;

/// An app with `GET /large`, and a `write` time of 300 milliseconds.
App<Object?, Object?> _largeApp() => App.build<Object?, Object?>(
  routes: [Route.of(_getLarge, (_) => const _LargeBody())],
  root: null,
  observability: _quiet,
).valueOrNull!;

/// Sends the headers of a `POST` to [path] with a body of 100 bytes, then only [sent] of the body. Then the client
/// stops and reads the response. Gives the response as text and the time until it came.
Future<(String, Duration)> _stall(int port, String sent, {String path = '/notes'}) async {
  final socket = await Socket.connect(InternetAddress.loopbackIPv4, port);
  final watch = Stopwatch()..start();
  socket.write(
    'POST $path HTTP/1.1\r\nhost: localhost\r\ncontent-type: application/json\r\ncontent-length: 100\r\n\r\n$sent',
  );
  await socket.flush();
  final text = await utf8.decodeStream(socket).timeout(const Duration(seconds: 10));
  socket.destroy();
  return (text, watch.elapsed);
}

/// Connects to [port], and sends [request] if it is not empty. Then waits until the server closes the connection.
/// Gives the text that the server sent.
Future<String> _waitForClose(int port, String request) async {
  final socket = await Socket.connect(InternetAddress.loopbackIPv4, port);
  socket.write(request);
  await socket.flush();
  final text = await utf8.decodeStream(socket).timeout(const Duration(seconds: 10));
  socket.destroy();
  return text;
}

/// Sends `GET /large`, and does not read for 2 seconds. Then reads the rest, and gives the number of bytes.
Future<int> _readLate(int port) async {
  final socket = await Socket.connect(InternetAddress.loopbackIPv4, port);
  socket.write('GET /large HTTP/1.1\r\nhost: localhost\r\n\r\n');
  await socket.flush();
  final done = Completer<int>();
  var length = 0;
  void finish() => done.isCompleted ? null : done.complete(length);
  final subscription = socket.listen(
    (chunk) => length += chunk.length,
    onError: (Object _) => finish(),
    onDone: finish,
  )..pause();
  await Future<void>.delayed(const Duration(seconds: 2));
  subscription.resume();
  final result = await done.future.timeout(const Duration(seconds: 10));
  await subscription.cancel();
  socket.destroy();
  return result;
}
