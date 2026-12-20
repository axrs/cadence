import 'dart:convert';

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:test/test.dart';

import 'support/chat_socket.dart';

const _conn = ConnectionId('conn_1');

const _noWait = RetryPolicy(backoff: Backoff.none());

/// A unit of work that keeps the options of each begin. The first work is the work of the open.
///
/// The commits after the open give the [commits], one after the other, and then pass.
final class _Unit {
  _Unit({this.commits = const []});

  final List<Checked<void>> commits;
  final List<WorkOptions> options = [];
  final List<String> log = [];

  late final UnitOfWork<Object?, Object?> work = TransactionUnitOfWork<Object?, Object?, int>(
    begin: (root, given) async {
      options.add(given);
      return Pass(options.length);
    },
    bind: (root, transaction, work) => null,
    commit: (transaction) async {
      final result = (transaction == 1 ? null : commits.elementAtOrNull(transaction - 2)) ?? Checked.ok;
      log.add(result.isPass ? 'commit' : 'refused');
      return result;
    },
    rollback: (transaction) async {
      log.add('rollback');
      return Checked.ok;
    },
    unbound: (root) => null,
    retry: _noWait,
  );
}

/// A handler that runs [receive] for each message, and answers the text.
final class _Handler extends SocketHandler<String, ChatText, ChatText> {
  _Handler([this.receive]);

  final Future<Checked<void>> Function()? receive;

  @override
  Future<Checked<Map<String, Object?>>> onOpen(String incoming, RequestContext ctx) async => const Pass({});

  @override
  Future<Checked<void>> onMessage(ChatText message, SocketContext ctx) async {
    ctx.effects.send(chatMessages, ctx.connectionId, message);
    return await receive?.call() ?? Checked.ok;
  }
}

/// Opens `conn_1` with the [unit], then sends one message. Gives the result and the texts that the client got.
Future<(Checked<void>, List<String>)> _send(
  _Unit unit, {
  Future<Checked<void>> Function()? receive,
  WorkOptions? routeWork,
  WorkOptions workDefaults = const WorkOptions(),
}) async {
  final (sockets, got) = (LocalSockets()..reserve(_conn), <String>[]);
  final app = chatApp(
    sender: sockets,
    handler: _Handler(receive),
    work: unit.work,
    routeWork: routeWork,
    workDefaults: workDefaults,
  );
  expect((await app.handle(open('lobby', user: 'ada', connectionId: _conn))).response.status, 101);
  sockets.attach(_conn, send: got.add, close: () async {});
  unit.log.clear();
  return (await app.socketRunner.message(_conn, '{"text":"hi"}'), got);
}

final _concurrent = Fail<void>(Issues.single(UnitOfWork.concurrentUpdate));

void main() {
  group('the work of a message', () {
    test('has the options of the route over the defaults of the app, and is not read-only', () async {
      final unit = _Unit();
      const limit = Duration(seconds: 2);
      await _send(
        unit,
        routeWork: const WorkOptions(isolation: .serializable),
        workDefaults: const WorkOptions(isolation: .readCommitted, timeout: limit),
      );
      final options = unit.options.last;
      expect((options.isolation, options.timeout, options.readOnly), (Isolation.serializable, limit, false));
    });

    test('is read-only if the route asks for it', () async {
      final unit = _Unit();
      await _send(unit, routeWork: const WorkOptions(readOnly: true));
      expect(unit.options.last.readOnly, isTrue);
    });

    test('does not begin with the scope none', () async {
      final unit = _Unit();
      final (result, got) = await _send(unit, routeWork: const WorkOptions(scope: .none));
      expect(result.isPass, isTrue);
      expect(got, hasLength(1));
      expect(unit.options, isEmpty);
    });

    test('runs again after a concurrent update, and the client gets one answer', () async {
      final unit = _Unit(commits: [_concurrent, _concurrent]);
      final (result, got) = await _send(unit);
      expect(result.isPass, isTrue);
      expect(unit.log, ['refused', 'refused', 'commit']);
      expect(got.map(jsonDecode), [
        {'text': 'hi'},
      ]);
    });

    test('stops after the attempts of the retry policy, and the client gets the conflict', () async {
      final unit = _Unit(commits: List.filled(5, _concurrent));
      final (result, got) = await _send(unit);
      expect(result.issuesOrNull?.single.kind, isA<Conflict>());
      expect(unit.log, hasLength(_noWait.attempts));
      expect(got.single, contains('"type":"error"'));
    });

    test('does not run again after a different conflict', () async {
      final unit = _Unit();
      final (result, _) = await _send(unit, receive: () async => Fail(Issues.single(const Conflict())));
      expect(result.isFail, isTrue);
      expect(unit.log, ['rollback']);
    });

    for (final (name, unit, receive) in [
      ('a failed handler', _Unit(), () async => Fail<void>(Issues.single(const Conflict()))),
      ('a failed commit', _Unit(commits: [Fail(Issues.single(const Conflict()))]), () async => Checked.ok),
    ]) {
      test('runs the actions of Work.onRollback after $name', () async {
        var undone = 0;
        Future<Checked<void>> undo() async {
          undone++;
          return Checked.ok;
        }

        await _send(
          unit,
          receive: () {
            Work.onRollback(undo);
            return receive();
          },
        );
        expect(undone, 1);
      });
    }
  });
}
