import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:test/test.dart';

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
  '/rooms/:room/chat',
  name: 'Chat',
  incoming: RequestContract<String>(name: 'IncomingRoom', read: _readRoom),
  messages: _lines,
  authentication: .required,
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
    if (message.text == 'bye') {
      ctx.effects.closeSocket(ctx.connectionId);
    } else {
      ctx.effects.send(_lines, ctx.connectionId, _Line('${ctx.identity?.subject}: ${message.text}'));
    }
    return Checked.ok;
  }
}

/// A job that sends a line to the connection of its input.
final class _NotifyHandler extends JobHandler<String> {
  const _NotifyHandler();

  @override
  Future<Checked<JobOutcome>> run(String job, JobContext ctx) async {
    ctx.effects.send(_lines, ConnectionId(job), const _Line('from a job'));
    return const Pass(JobOutcome.done());
  }
}

const _notify = Job<String, Object?>(
  name: 'Notify',
  incoming: Contract<String>(name: 'ConnectionId', schema: TextRule(), toData: _same),
  create: _notifyHandler,
  work: WorkOptions(scope: .none),
);

JobHandler<String> _notifyHandler(Object? deps) => const _NotifyHandler();

Object? _same(String value) => value;

/// Gives the subject `ada` for `Bearer tok_ada`. With no header, the caller is anonymous.
final class _BearerAuth implements Authenticator<Object?> {
  const _BearerAuth();

  @override
  Future<AuthOutcome> authenticate(RawRequest request, Object? deps) async => switch (request.header('authorization')) {
    'Bearer tok_ada' => const Authenticated(Identity(subject: 'ada', issuer: 'test', kind: .user)),
    _ => const Anonymous(),
  };
}

App<Object?, Object?> _app() => _built(
  App.build<Object?, Object?>(
    routes: [Route.of(_chat, (deps) => const _ChatHandler())],
    root: null,
    work: FakeUnitOfWork<Object?>(),
    effects: EffectHandling(outbox: (_) => FakeOutboxStore()),
    authenticator: const _BearerAuth(),
    jobs: Jobs(registry: JobRegistry([_notify]), store: (_) => FakeJobStore()),
    sockets: Sockets(store: InMemoryConnectionStore(), sender: LocalSockets()),
  ),
);

App<Object?, Object?> _built(Checked<App<Object?, Object?>> built) => switch (built) {
  Pass(:final value) => value,
  Fail(:final issues) => throw StateError('$issues'),
};

const _ada = {'authorization': 'Bearer tok_ada'};

void main() {
  group('MkApp of an app with a socket endpoint', () {
    test('MkApp.of builds with the sockets of the app, and sends a request', () async {
      final app = _app();
      final test = MkApp.of(app);
      expect(test.app.connections, same(app.connections));
      expect(test.app.socketSender, same(app.socketSender));
      final routes = [for (final route in test.app.effectRegistry.routes) route.name];
      expect(routes.where((name) => name == SocketSend.routeName), hasLength(1));
      expect(
        await test.send(MkRequest.get('/rooms/lobby/chat').header('authorization', 'Bearer tok_ada')),
        hasStatus(426),
      );
    });

    test('MkApp.of takes other sockets in place of the sockets of the app', () {
      final store = InMemoryConnectionStore();
      final test = MkApp.of(
        _app(),
        sockets: Sockets(store: store, sender: LocalSockets()),
      );
      expect(test.app.connections, same(store));
    });

    test('MkApp.new builds with the sockets', () async {
      final test = MkApp<Object?>(
        routes: [Route.of(_chat, (deps) => const _ChatHandler())],
        deps: null,
        authenticator: const _BearerAuth(),
        sockets: Sockets(store: InMemoryConnectionStore(), sender: LocalSockets()),
      );
      expect(await test.send(MkRequest.get('/rooms/lobby/chat')), hasStatus(401));
    });
  });

  group('MkSocket', () {
    test('opens a socket, and records the first message of onOpen', () async {
      final socket = await MkSocket.open(_app(), '/rooms/lobby/chat', headers: _ada);
      expect(socket.isOpen, isTrue);
      expect(socket.messages, [
        {'text': 'welcome to lobby'},
      ]);
    });

    test('an open that the engine refuses gives the response', () async {
      final socket = await MkSocket.open(_app(), '/rooms/lobby/chat');
      expect(socket.isOpen, isFalse);
      expect(socket.response.status, 401);
    });

    test('send runs the handler and records the answer', () async {
      final socket = await MkSocket.open(_app(), '/rooms/lobby/chat', headers: _ada);
      expect(await socket.send({'text': 'hello'}), isA<Pass<void>>());
      expect(socket.messages.last, {'text': 'ada: hello'});
    });

    test('a wrong message records an error message', () async {
      final socket = await MkSocket.open(_app(), '/rooms/lobby/chat', headers: _ada);
      await socket.send({'words': 'hello'});
      expect(socket.errors.single['status'], 422);
    });

    test('closeSocket closes the socket from the server', () async {
      final socket = await MkSocket.open(_app(), '/rooms/lobby/chat', headers: _ada);
      await socket.send({'text': 'bye'});
      expect(socket.closedByServer, isTrue);
    });

    test('close removes the connection from the store', () async {
      final app = _app();
      final socket = await MkSocket.open(app, '/rooms/lobby/chat', headers: _ada);
      expect(await socket.close(), isA<Pass<void>>());
      expect((app.connections! as InMemoryConnectionStore).connections, isEmpty);
    });

    test('a job sends a message to an open socket', () async {
      final app = _app();
      final socket = await MkSocket.open(app, '/rooms/lobby/chat', headers: _ada);
      final now = DateTime.utc(2026);
      final attempt = await JobRunner.of(app).attempt(
        QueuedJob(jobId: const JobId('job_1'), name: 'Notify', input: socket.id, enqueuedAt: now, dueAt: now),
      );
      expect(attempt.passed, isTrue);
      expect(socket.messages.last, {'text': 'from a job'});
    });
  });
}
