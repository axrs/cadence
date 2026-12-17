import 'dart:convert';

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:test/test.dart';

import 'support/chat_socket.dart';

/// An app with one open connection `conn_1` to the room `lobby`, and the texts that the socket got.
typedef _Chat = ({App<Object?, Object?> app, SocketRunner<Object?, Object?> runner, List<String> got});

Future<_Chat> _openChat({
  ChatHandler? handler,
  InMemoryConnectionStore? store,
  SecurityPolicy? security,
  UnitOfWork<Object?, Object?> work = const UnitOfWork.none(reason: 'a test'),
  LogPolicy? logs,
}) async {
  final (sockets, got) = (LocalSockets(), <String>[]);
  final app = chatApp(
    sender: sockets,
    handler: handler,
    store: store,
    security: security ?? const SecurityPolicy.strict(),
    work: work,
    observability: logs == null ? null : Observability(logs: logs),
  );
  sockets.reserve(const ConnectionId('conn_1'));
  final handled = await app.handle(open('lobby', user: 'ada', connectionId: 'conn_1'));
  expect(handled.response.status, 101);
  sockets.attach(const ConnectionId('conn_1'), send: got.add, close: () async => got.add('closed'));
  return (app: app, runner: SocketRunner(app), got: got);
}

const _conn = ConnectionId('conn_1');

/// A unit of work that writes `begin`, `commit` and `rollback` to [log].
UnitOfWork<Object?, Object?> _loggedWork(List<String> log) => TransactionUnitOfWork<Object?, Object?, int>(
  begin: (root, options) async {
    log.add('begin');
    return const Pass(1);
  },
  bind: (root, transaction, work) => null,
  commit: (transaction) async {
    log.add('commit');
    return Checked.ok;
  },
  rollback: (transaction) async {
    log.add('rollback');
    return Checked.ok;
  },
);

/// The `requestId` of the problem of an `error` message.
Object? _errorRequestId(String text) =>
    ((jsonDecode(text) as Map<String, Object?>)['problem']! as Map<String, Object?>)['requestId'];

/// The code of the first issue of an `error` message.
String _errorCode(String text) {
  final message = jsonDecode(text) as Map<String, Object?>;
  expect(message['type'], 'error');
  final problem = message['problem']! as Map<String, Object?>;
  return ((problem['issues']! as List<Object?>).first! as Map<String, Object?>)['code']! as String;
}

void main() {
  group('a message of a socket', () {
    test('runs onMessage with the In contract, and sends the answer after the commit', () async {
      final chat = await _openChat();
      expect(await chat.runner.message(_conn, '{"text":"hi"}'), isA<Pass<void>>());
      expect(chat.got.map(jsonDecode), [
        {'text': 'lobby: hi'},
      ]);
    });

    test('a message that the In contract refuses gets an error message, and the socket stays open', () async {
      final store = InMemoryConnectionStore();
      final chat = await _openChat(store: store);
      final result = await chat.runner.message(_conn, '{"words":"hi"}');
      expect(result.issuesOrNull!.first.kind, isA<Required>());
      expect(_errorCode(chat.got.single), 'cadence.required');
      expect(store.connections, hasLength(1));
    });

    for (final (text, log) in [
      ('hi', ['begin', 'commit']),
      ('fail', ['begin', 'rollback']),
      ('throw', ['begin', 'rollback']),
    ]) {
      test('the message "$text" gives the work $log', () async {
        final calls = <String>[];
        final chat = await _openChat(work: _loggedWork(calls));
        calls.clear();
        await chat.runner.message(_conn, '{"text":"$text"}');
        expect(calls, log);
      });
    }

    test('the log has the exception of a handler that throws, with the call id', () async {
      final lines = <String>[];
      final chat = await _openChat(logs: LogPolicy.json(write: lines.add));
      final result = await chat.runner.message(_conn, '{"text":"throw"}');
      expect(result.isFail, isTrue);
      final records = lines.map((line) => jsonDecode(line) as Map<String, Object?>);
      final thrown = records.where((record) => record['handler.threw'] == true).single;
      expect(thrown, allOf(containsPair('level', 'error'), containsPair('connectionId', _conn), contains('callId')));
      expect(thrown, allOf(containsPair('event', 'message'), contains('stackTrace'), contains('errorType')));
      expect(_errorRequestId(chat.got.last), thrown['callId']);
    });

    test('a handler that throws gets Unexpected, and the socket stays open', () async {
      final chat = await _openChat(work: _loggedWork([]));
      final result = await chat.runner.message(_conn, '{"text":"throw"}');
      expect(result.issuesOrNull!.single.kind, isA<Unexpected>());
      expect(await chat.runner.message(_conn, '{"text":"hi"}'), isA<Pass<void>>());
    });

    test('a message has the limits of a JSON body: duplicate keys and deep nesting are refused', () async {
      final chat = await _openChat();
      final duplicate = await chat.runner.message(_conn, '{"text":"a","text":"b"}');
      expect(duplicate.issuesOrNull!.single.kind, isA<Malformed>());
      final deep = await chat.runner.message(_conn, '${'[' * 30000}${']' * 30000}');
      expect(deep.isFail, isTrue);
      expect(chat.got.map(_errorCode), hasLength(2));
    });

    test('a text that is not JSON gets an error message with Malformed', () async {
      final chat = await _openChat();
      await chat.runner.message(_conn, '{"text":');
      expect(_errorCode(chat.got.single), 'cadence.malformed');
    });

    test('a message larger than the limit gets PayloadTooLarge', () async {
      const limits = RequestLimits.standard(sockets: SocketLimits(messageBytes: 10));
      final chat = await _openChat(security: const SecurityPolicy.strict(limits: limits));
      await chat.runner.message(_conn, '{"text":"a long text"}');
      expect(_errorCode(chat.got.single), 'cadence.payload_too_large');
    });

    test('access refuses a message before onMessage', () async {
      final chat = await _openChat();
      final result = await chat.runner.message(_conn, '{"text":"secret"}');
      expect(result.issuesOrNull!.single.kind, const Forbidden(permission: 'chat.secret'));
      expect(chat.got, hasLength(1));
      expect(_errorCode(chat.got.single), 'cadence.forbidden');
    });

    test('a Fail of onMessage gets an error message', () async {
      final chat = await _openChat();
      await chat.runner.message(_conn, '{"text":"fail"}');
      expect(_errorCode(chat.got.single), 'cadence.conflict');
    });

    test('an answer that the Out contract refuses fails the work, and is not sent', () async {
      final chat = await _openChat();
      final result = await chat.runner.message(_conn, '{"text":"long"}');
      expect(result.issuesOrNull, isNotNull);
      expect(chat.got, hasLength(1));
      expect(jsonDecode(chat.got.single), containsPair('type', 'error'));
    });

    test('closeSocket closes the socket after the commit', () async {
      final chat = await _openChat();
      await chat.runner.message(_conn, '{"text":"bye"}');
      expect(chat.got, ['closed']);
    });

    test('a message to a connection that is not in the store is NotFound', () async {
      final chat = await _openChat();
      final result = await chat.runner.message(const ConnectionId('conn_2'), '{"text":"hi"}');
      expect(result.issuesOrNull!.single.kind, const NotFound('connection'));
    });

    test('an HTTP handler can send to an open socket', () async {
      final chat = await _openChat();
      final effects = Effects()..send(chatMessages, _conn, const ChatText('news'));
      expect(chat.app.effectRegistry.routeFor(effects.records.single.effect)?.name, SocketSend.routeName);
    });
  });

  group('the effects of onOpen', () {
    test('a first message of onOpen reaches the socket, and the connection is stored, with no work', () async {
      final (store, sockets, got) = (InMemoryConnectionStore(), LocalSockets(), <String>[]);
      final app = chatApp(store: store, sender: sockets, handler: _WelcomeHandler());
      sockets.reserve(_conn);
      final handled = await app.handle(open('lobby', user: 'ada', connectionId: 'conn_1'));
      await handled.afterResponse?.call();
      sockets.attach(_conn, send: got.add, close: () async {});
      expect(handled.socket?.id, _conn);
      expect(store.connections, hasLength(1));
      expect(got.map(jsonDecode), [
        {'text': 'welcome'},
      ]);
    });
  });

  group('the close of a socket', () {
    test('runs onClose and removes the connection from the store', () async {
      final (handler, store) = (ChatHandler(), InMemoryConnectionStore());
      final chat = await _openChat(handler: handler, store: store);
      expect(await chat.runner.close(_conn), isA<Pass<void>>());
      expect(handler.closed, [_conn]);
      expect(store.connections, isEmpty);
    });

    test('the close of an unknown connection does nothing', () async {
      final handler = ChatHandler();
      final chat = await _openChat(handler: handler);
      expect(await chat.runner.close(const ConnectionId('conn_2')), isA<Pass<void>>());
      expect(handler.closed, isEmpty);
    });
  });

  group('LocalSockets', () {
    test('keeps the messages to a reserved connection until the attach', () async {
      final (sockets, got) = (LocalSockets(), <String>[]);
      sockets.reserve(_conn);
      await sockets.send(_conn, 'welcome');
      expect(got, isEmpty);
      sockets.attach(_conn, send: got.add, close: () async {});
      expect(got, ['welcome']);
    });

    test('a send to a connection that is not reserved is NotFound', () async {
      final result = await LocalSockets().send(_conn, 'hi');
      expect(result.issuesOrNull!.single.kind, const NotFound('connection'));
    });

    test('detach drops the connection', () async {
      final sockets = LocalSockets()..reserve(_conn);
      sockets.detach(_conn);
      expect(sockets.ids, isEmpty);
    });
  });
}

/// A chat handler that sends a first message in `onOpen`.
final class _WelcomeHandler extends SocketHandler<String, ChatText, ChatText> {
  @override
  Future<Checked<Map<String, Object?>>> onOpen(String incoming, RequestContext ctx) async {
    ctx.effects.send(chatMessages, ctx.connectionId!, const ChatText('welcome'));
    return Pass({'room': incoming});
  }

  @override
  Future<Checked<void>> onMessage(ChatText message, SocketContext ctx) async => Checked.ok;
}
