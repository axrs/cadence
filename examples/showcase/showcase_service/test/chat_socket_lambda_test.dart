import 'dart:convert';

import 'package:cadence/cadence.dart';
import 'package:cadence_lambda/cadence_lambda.dart';
import 'package:cadence_lambda_test/cadence_lambda_test.dart';
import 'package:showcase_service/showcase_service.dart';
import 'package:test/test.dart';

/// An event of an API Gateway WebSocket API for the connection `conn-1`.
Map<String, Object?> _event(String type, {String? token = 'usr_ada', String? body}) => {
  'headers': {'Authorization': ?(token == null ? null : 'Bearer $token')},
  if (type == 'CONNECT') 'queryStringParameters': {'room': 'lobby'},
  'requestContext': {
    'routeKey': switch (type) {
      'CONNECT' => r'$connect',
      'DISCONNECT' => r'$disconnect',
      _ => r'$default',
    },
    'eventType': type,
    'connectionId': 'conn-1',
    'requestId': 'req-$type',
    'domainName': 'chat.example.com',
    'stage': 'live',
  },
  'body': ?body,
  'isBase64Encoded': false,
};

/// Serves the [events] with the showcase app on Lambda. Gives the root, the answers to API Gateway, and the texts
/// that the app sent to the socket.
Future<({ShowcaseRoot root, List<Object?> answers, List<String> sent})> _serve(
  List<Map<String, Object?>> events,
) async {
  final root = ShowcaseRoot();
  final sent = <String>[];
  // API Gateway holds the socket. Here the sockets of the root give each message to the list.
  root.sockets
    ..reserve(const ConnectionId('conn-1'))
    ..attach(const ConnectionId('conn-1'), send: sent.add, close: () async {});
  final api = MkRuntimeApi();
  for (final event in events) {
    api.enqueue(event);
  }
  await LambdaRuntime(api).serve(
    init: () async => buildShowcaseApp(
      root,
      observability: Observability(logs: LogPolicy.json(write: (_) {})),
    ),
    sockets: const WebSocketEvents(),
  );
  final answers = [for (final _ in events) api.takeResponse().valueOrNull?['statusCode']];
  return (root: root, answers: answers, sent: sent);
}

void main() {
  group('the chat socket on Lambda', () {
    test('an anonymous open is refused', () async {
      final served = await _serve([_event('CONNECT', token: null)]);
      expect(served.answers, [401]);
      expect(served.root.connections.connections, isEmpty);
    });

    test('a line gets an answer with the subject and the room', () async {
      final served = await _serve([_event('CONNECT'), _event('MESSAGE', body: '{"text":"hello"}')]);
      expect(served.answers, [200, 200]);
      expect(served.sent.map(jsonDecode), [
        {'text': 'usr_ada in lobby: hello'},
      ]);
    });

    test('a wrong line gets an error message, and the socket stays open', () async {
      final served = await _serve([
        _event('CONNECT'),
        _event('MESSAGE', body: '{"words":"hello"}'),
        _event('MESSAGE', body: '{"text":"again"}'),
      ]);
      final [error, again] = served.sent.map(jsonDecode).toList();
      expect((error! as Map<String, Object?>)['type'], 'error');
      expect('$error', contains('cadence.required'));
      expect(again, {'text': 'usr_ada in lobby: again'});
    });

    test('the close of the client removes the connection', () async {
      final served = await _serve([_event('CONNECT'), _event('DISCONNECT')]);
      expect(served.answers, [200, 200]);
      expect(served.root.connections.connections, isEmpty);
    });
  });
}
