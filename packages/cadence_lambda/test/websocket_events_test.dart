import 'dart:convert';

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_lambda/cadence_lambda.dart';
import 'package:test/test.dart';

import 'lambda_runtime_test.dart' show ScriptedClient;

final class _Line {
  const _Line(this.text);
  final String text;

  static const contract = Contract<_Line>(name: 'Line', schema: ObjectRule(_read), toData: _toData);

  static Checked<_Line> _read(ObjectReader f) {
    final text = f.required('text', const TextRule(minLength: 1));
    return f.build(() => _Line(text.value));
  }

  static Object? _toData(_Line line) => {'text': line.text};
}

const _lines = SocketMessages<_Line, _Line>(incoming: _Line.contract, outgoing: _Line.contract);

Checked<String> _readRoom(RequestReader r) {
  final room = r.path('room', const TextRule());
  return r.build(() => room.value);
}

const _chat = Endpoint<String>.socket(
  '/chat/:room',
  name: 'Chat',
  incoming: RequestContract<String>(name: 'IncomingRoom', read: _readRoom),
  messages: _lines,
  authentication: .required,
);

const _news = Endpoint<String>.socket(
  '/news/:room',
  name: 'News',
  incoming: RequestContract<String>(name: 'IncomingNews', read: _readRoom),
  messages: _lines,
  authentication: .none,
);

final class _ChatHandler extends SocketHandler<String, _Line, _Line> {
  const _ChatHandler();

  @override
  Future<Checked<Map<String, Object?>>> onOpen(String incoming, RequestContext ctx) async {
    ctx.effects.send(_lines, ctx.connectionId!, _Line('welcome to $incoming'));
    return Pass({'room': incoming});
  }

  @override
  Future<Checked<void>> onMessage(_Line message, SocketContext ctx) async {
    ctx.effects.send(
      _lines,
      ctx.connectionId,
      _Line('${ctx.identity?.subject} in ${ctx.data['room']}: ${message.text}'),
    );
    return Checked.ok;
  }
}

final class _BearerAuth implements Authenticator<Object?> {
  const _BearerAuth();

  @override
  Future<AuthOutcome> authenticate(RawRequest request, Object? deps) async => switch (request.header('authorization')) {
    'Bearer tok_ada' => const Authenticated(Identity(subject: 'ada', issuer: 'test', kind: .user)),
    _ => const Anonymous(),
  };
}

/// Records each message that the app sends.
final class _Sent implements SocketSender {
  final texts = <String, List<String>>{};

  @override
  Future<Checked<void>> send(ConnectionId id, String text) async {
    (texts[id.value] ??= []).add(text);
    return Checked.ok;
  }

  @override
  Future<Checked<void>> close(ConnectionId id) async => Checked.ok;
}

typedef _Chat = ({App<Object?, Object?> app, InMemoryConnectionStore store, _Sent sent});

_Chat _app({List<Route<Object?, Object?>>? routes, SocketLimits sockets = const SocketLimits()}) {
  final (store, sent) = (InMemoryConnectionStore(), _Sent());
  final built = App.build<Object?, Object?>(
    routes: routes ?? [Route.of(_chat, (deps) => const _ChatHandler())],
    root: null,
    work: const UnitOfWork.none(reason: 'a test'),
    authenticator: const _BearerAuth(),
    security: SecurityPolicy.strict(limits: RequestLimits.standard(sockets: sockets)),
    sockets: Sockets(store: store, sender: sent),
  );
  return switch (built) {
    Pass(:final value) => (app: value, store: store, sent: sent),
    Fail(:final issues) => throw StateError('$issues'),
  };
}

Map<String, Object?> _event(
  String type, {
  Map<String, String>? query,
  Map<String, String> headers = const {},
  String? body,
  bool base64 = false,
}) => {
  'headers': headers,
  'queryStringParameters': ?query,
  'requestContext': {
    'routeKey': switch (type) {
      'CONNECT' => r'$connect',
      'DISCONNECT' => r'$disconnect',
      _ => r'$default',
    },
    'eventType': type,
    'connectionId': 'abc=',
    'requestId': 'req-1',
    'domainName': 'ws.example.com',
    'stage': 'prod',
    'identity': {'sourceIp': '203.0.113.9'},
  },
  'body': ?body,
  'isBase64Encoded': base64,
};

Invocation _invocation(Map<String, Object?> event) => Invocation(
  requestId: 'inv-1',
  deadline: DateTime.now().add(const Duration(minutes: 1)),
  functionArn: 'arn:aws:lambda:eu-west-1:123:function:chat',
  payload: event,
);

Future<Object?> _answer(_Chat chat, Map<String, Object?> event, {Endpoint<Object?>? socket = _chat}) async {
  final reply = switch (await answerWebSocket(chat.app, _invocation(event), socket: socket)) {
    Pass(value: final BufferedReply value) => value,
    final other => throw StateError('$other'),
  };
  await reply.afterResponse?.call();
  return reply.payload;
}

const _ada = {'Authorization': 'Bearer tok_ada'};

void main() {
  group('webSocketEventTypeOf', () {
    test('reads the kind of each event of a WebSocket API', () {
      expect(webSocketEventTypeOf(_event('CONNECT')), WebSocketEventType.connect);
      expect(webSocketEventTypeOf(_event('MESSAGE')), WebSocketEventType.message);
      expect(webSocketEventTypeOf(_event('DISCONNECT')), WebSocketEventType.disconnect);
    });

    test('an HTTP event is not a WebSocket event', () {
      expect(webSocketEventTypeOf({'httpMethod': 'GET', 'path': '/', 'requestContext': <String, Object?>{}}), isNull);
      expect(webSocketEventTypeOf(null), isNull);
    });
  });

  group('the open', () {
    test('a path parameter comes from the query, and a 101 is the status 200', () async {
      final chat = _app();
      final reply = await _answer(chat, _event('CONNECT', query: {'room': 'lobby'}, headers: _ada));
      expect(reply, {'statusCode': 200});
      expect(chat.store.connections.single.data, {'room': 'lobby'});
      expect(chat.sent.texts['abc='], [
        jsonEncode({'text': 'welcome to lobby'}),
      ]);
    });

    test('an anonymous open gets 401, and API Gateway does not open the socket', () async {
      final chat = _app();
      final reply = await _answer(chat, _event('CONNECT', query: {'room': 'lobby'}));
      expect((reply! as Map<String, Object?>)['statusCode'], 401);
      expect(chat.store.connections, isEmpty);
    });

    test('a path parameter that is not in the query is 422 with its path', () async {
      final reply = await _answer(_app(), _event('CONNECT', headers: _ada));
      final map = reply! as Map<String, Object?>;
      expect(map['statusCode'], 422);
      expect(map['body'], contains('/query/room'));
    });

    test('an app with no socket endpoint gets 404', () async {
      final reply = await _answer(_app(), _event('CONNECT', headers: _ada), socket: null);
      expect((reply! as Map<String, Object?>)['statusCode'], 404);
    });
  });

  group('the messages and the close', () {
    test('a message runs the handler, and the answer goes to the sender', () async {
      final chat = _app();
      await _answer(chat, _event('CONNECT', query: {'room': 'lobby'}, headers: _ada));
      expect(await _answer(chat, _event('MESSAGE', body: '{"text":"hello"}')), {'statusCode': 200});
      expect(chat.sent.texts['abc='], contains(jsonEncode({'text': 'ada in lobby: hello'})));
    });

    test('a message in base64 is read as UTF-8 text', () async {
      final chat = _app();
      await _answer(chat, _event('CONNECT', query: {'room': 'lobby'}, headers: _ada));
      await _answer(chat, _event('MESSAGE', body: base64Encode(utf8.encode('{"text":"héllo"}')), base64: true));
      expect(chat.sent.texts['abc='], contains(jsonEncode({'text': 'ada in lobby: héllo'})));
    });

    test('a wrong message gets an error message, and the status 200', () async {
      final chat = _app();
      await _answer(chat, _event('CONNECT', query: {'room': 'lobby'}, headers: _ada));
      expect(await _answer(chat, _event('MESSAGE', body: '{"words":"hello"}')), {'statusCode': 200});
      expect(chat.sent.texts['abc=']!.last, contains('"type":"error"'));
    });

    test('the close removes the connection', () async {
      final chat = _app();
      await _answer(chat, _event('CONNECT', query: {'room': 'lobby'}, headers: _ada));
      expect(await _answer(chat, _event('DISCONNECT')), {'statusCode': 200});
      expect(chat.store.connections, isEmpty);
    });
  });

  group('LambdaRuntime.serve', () {
    test('gives each WebSocket event to the socket endpoint of the app', () async {
      final chat = _app();
      final client = ScriptedClient([
        _event('CONNECT', query: {'room': 'lobby'}, headers: _ada),
        _event('MESSAGE', body: '{"text":"hello"}'),
        _event('DISCONNECT'),
      ]);
      await LambdaRuntime(client).serve(init: () => Pass(chat.app), sockets: const WebSocketEvents());
      expect(client.log.where((line) => line.startsWith('respond')), [
        'respond: inv_1 {statusCode: 200}',
        'respond: inv_2 {statusCode: 200}',
        'respond: inv_3 {statusCode: 200}',
      ]);
      expect(chat.sent.texts['abc='], hasLength(2));
      expect(chat.store.connections, isEmpty);
    });

    test('two socket endpoints and no name go to /init/error', () async {
      final client = ScriptedClient(const []);
      final routes = [
        Route<Object?, Object?>.of(_chat, (deps) => const _ChatHandler()),
        Route<Object?, Object?>.of(_news, (deps) => const _ChatHandler()),
      ];
      final result =
          await LambdaRuntime(
            client,
          ).serve(
            init: () => Pass(_app(routes: routes).app),
            sockets: const WebSocketEvents(),
          );
      expect(result, isA<Fail<void>>());
      expect(client.log, ['init error: Runtime.InitError']);
    });
  });

  group('WebSocketEvents', () {
    final chatRoute = Route<Object?, Object?>.of(_chat, (deps) => const _ChatHandler());
    final newsRoute = Route<Object?, Object?>.of(_news, (deps) => const _ChatHandler());

    test('serves the only socket endpoint of the app', () {
      expect(const WebSocketEvents().socketOf(_app().app).valueOrNull?.name, 'Chat');
    });

    test('serves the socket endpoint that the environment names', () {
      final app = _app(routes: [chatRoute, newsRoute]).app;
      final events = WebSocketEvents.fromEnvironment(environment: {WebSocketEvents.variable: 'News'});
      expect(events.socketOf(app).valueOrNull?.name, 'News');
    });

    test('two socket endpoints and no name is an issue', () {
      final app = _app(routes: [chatRoute, newsRoute]).app;
      final issues = const WebSocketEvents().socketOf(app).issuesOrNull;
      expect(issues?.first.at.pointer, '/environment/CADENCE_SOCKET_ENDPOINT');
    });

    test('a name of no socket endpoint is an issue', () {
      final issues = const WebSocketEvents(endpoint: 'Talk').socketOf(_app().app).issuesOrNull;
      expect(issues?.first.code, 'cadence.not_found');
    });
  });

  group('socketLimitWarnings', () {
    test('the default limits fit API Gateway', () {
      expect(socketLimitWarnings(_app().app), isEmpty);
    });

    test('a larger message and a longer idle time are warnings', () {
      final app = _app(
        sockets: const SocketLimits(messageBytes: 256 * 1024, idle: Duration(minutes: 30)),
      ).app;
      expect(
        [for (final warning in socketLimitWarnings(app)) warning.kind],
        [
          isA<Inconsistent>().having((kind) => kind.fields, 'fields', ['sockets.messageBytes']),
          isA<Inconsistent>().having((kind) => kind.fields, 'fields', ['sockets.idle']),
        ],
      );
    });

    test('a limit that only a server applies is a warning', () {
      final app = _app(sockets: const SocketLimits(messagesPerSecond: 5, connections: 100)).app;
      expect(
        [for (final warning in socketLimitWarnings(app)) (warning.kind as Inconsistent).fields.single],
        ['sockets.messagesPerSecond', 'sockets.connections'],
      );
    });

    test('an app with no socket endpoint gets no warning', () {
      final app = App.build<Object?, Object?>(
        routes: const [],
        root: null,
        work: const UnitOfWork.none(reason: 'a test'),
        security: const SecurityPolicy.strict(
          limits: RequestLimits.standard(sockets: SocketLimits(messageBytes: 256 * 1024)),
        ),
      ).valueOrNull!;
      expect(socketLimitWarnings(app), isEmpty);
    });
  });
}
