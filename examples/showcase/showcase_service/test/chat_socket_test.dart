import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_relic/cadence_relic.dart';
import 'package:cadence_server/cadence_server.dart';
import 'package:cadence_shelf/cadence_shelf.dart';
import 'package:showcase_service/showcase_service.dart';
import 'package:test/test.dart';

/// A server of the showcase: its URI, its root, and the function that closes it.
typedef _Served = ({Uri uri, ShowcaseRoot root, Future<void> Function() close});

Checked<App<ShowcaseRoot, ShowcaseRoot>> _build(ShowcaseRoot root) => buildShowcaseApp(
  root,
  observability: Observability(logs: LogPolicy.json(write: (_) {})),
);

final _runtimes = <String, Future<_Served> Function()>{
  'shelf': () async {
    final root = ShowcaseRoot();
    final server = (await startShelf(() async => _build(root), port: 0, out: StringBuffer())).valueOrNull!;
    return (uri: server.uri, root: root, close: server.close);
  },
  'cadence_server': () async {
    final root = ShowcaseRoot();
    final server = (await ServerWorker.start(_build(root).valueOrNull!, port: 0)).valueOrNull!;
    return (uri: server.uri, root: root, close: server.close);
  },
  'relic': () async {
    final root = ShowcaseRoot();
    final server = (await startRelic(() async => _build(root), port: 0, out: StringBuffer())).valueOrNull!;
    return (uri: server.uri, root: root, close: server.close);
  },
};

Future<WebSocket> _connect(_Served served, {String? token = 'usr_ada'}) => WebSocket.connect(
  '${served.uri.replace(scheme: 'ws').resolve('/chat/lobby')}',
  headers: {'authorization': ?(token == null ? null : 'Bearer $token')},
);

Future<void> _until(bool Function() done) async {
  for (var i = 0; i < 100 && !done(); i++) {
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }
}

void main() {
  for (final MapEntry(key: name, value: start) in _runtimes.entries) {
    group('the chat socket on $name', () {
      late _Served served;

      setUp(() async => served = await start());

      tearDown(() => served.close());

      test('an anonymous open is refused', () async {
        await expectLater(_connect(served, token: null), throwsA(isA<WebSocketException>()));
        expect(served.root.connections.connections, isEmpty);
      });

      test('a line gets an answer with the subject and the room', () async {
        final socket = await _connect(served);
        final answers = StreamIterator(socket);
        socket.add('{"text":"hello"}');
        expect(await answers.moveNext(), isTrue);
        expect(jsonDecode(answers.current as String), {'text': 'usr_ada in lobby: hello'});
        await socket.close();
      });

      test('a wrong line gets an error message, and the socket stays open', () async {
        final socket = await _connect(served);
        final answers = StreamIterator(socket);
        socket.add('{"words":"hello"}');
        expect(await answers.moveNext(), isTrue);
        final error = jsonDecode(answers.current as String) as Map<String, Object?>;
        expect(error['type'], 'error');
        expect('${error['problem']}', contains('cadence.required'));
        socket.add('{"text":"again"}');
        expect(await answers.moveNext(), isTrue);
        expect(jsonDecode(answers.current as String), {'text': 'usr_ada in lobby: again'});
        await socket.close();
      });

      test('the close of the client removes the connection', () async {
        final socket = await _connect(served);
        await _until(() => served.root.connections.connections.isNotEmpty);
        expect(served.root.connections.connections, hasLength(1));
        await socket.close();
        await _until(() => served.root.connections.connections.isEmpty);
        expect(served.root.connections.connections, isEmpty);
      });

      test('the open does not agree to compression', () async {
        final socket = await _connect(served);
        expect(socket.extensions, isEmpty);
        await socket.close();
      });

      test('a message larger than the limit closes the socket with 1009', () async {
        final socket = await _connect(served);
        socket.add('{"text":"${'x' * (64 * 1024)}"}');
        await socket.drain<void>();
        expect(socket.closeCode, WebSocketStatus.messageTooBig);
        await _until(() => served.root.connections.connections.isEmpty);
        expect(served.root.connections.connections, isEmpty);
      });
    });
  }
}
