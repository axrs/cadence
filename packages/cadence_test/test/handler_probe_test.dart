import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:test/test.dart';

Checked<String> readName(RequestReader r) {
  final name = r.path('name', const TextRule());
  return r.build(() => name());
}

const greet = Endpoint<String>(
  name: 'Greet',
  method: HttpMethod.post,
  path: '/greetings/:name',
  incoming: RequestContract<String>(name: 'IncomingGreet', read: readName),
  authentication: Authentication.optional,
  idempotency: Idempotency.notApplicable(reason: 'a greeting changes nothing'),
  responses: {204: ResponseSpec.empty()},
  issues: {NotFound.info},
);

/// Finds a greeting by name: `ada` is there, `old` is gone, `moved` moved, and each other name is missing.
final class GreetingHandler extends ResourceHandler<String, String> {
  const GreetingHandler();

  @override
  Future<Lookup<String>> load(String incoming, RequestContext ctx) async => switch (incoming) {
    'ada' => const Lookup.found('hello ada'),
    'old' => const Lookup.gone(),
    'moved' => Lookup.moved(Uri.parse('/greetings/ada'), permanent: true),
    'hidden' => Lookup.missing(NotFound('greeting', incoming)),
    _ => const Lookup.missing(),
  };

  @override
  Future<Reply> handleFound(String incoming, String resource, RequestContext ctx) async => const Reply.noContent();

  @override
  Future<Reply> handleMissing(String incoming, RequestContext ctx) async =>
      Reply.created(Payload.empty, location: Uri.parse('/greetings/$incoming'));
}

/// Greets the name, and adds the subject of the caller to the log. The name `nobody` gives a 404.
final class GreetHandler extends ActionHandler<String> {
  GreetHandler(this.log);
  final List<String> log;

  @override
  Future<Reply> handle(String incoming, RequestContext ctx) async {
    if (incoming == 'nobody') return Reply.fail(NotFound('name', incoming));
    log.add('${ctx.requestId} ${ctx.identity?.subject ?? 'anonymous'} greets $incoming');
    return const Reply.noContent();
  }
}

void main() {
  late List<String> log;
  late HandlerProbe<String> probe;

  setUp(() {
    log = [];
    probe = HandlerProbe(greet, GreetHandler(log));
  });

  test('send parses the request and calls the handler through the engine', () async {
    expect(await probe.send(MkRequest.post('/greetings/ada')), hasStatus(204));
    final missing = await probe.send(MkRequest.post('/greetings/nobody'));
    expect(missing, hasStatus(404));
    expect(missing, hasIssue(code: 'cadence.not_found'));
    expect(log, ['req_1 anonymous greets ada']);
  });

  test('send uses the authenticator that the test gives', () async {
    final probe = HandlerProbe(greet, GreetHandler(log), authenticator: MkAuthenticator.as('ops'));
    await probe.send(MkRequest.post('/greetings/ada'));
    expect(log, ['req_1 ops greets ada']);
  });

  test('send applies strict mode', () async {
    const undocumented = Endpoint<String>(
      name: 'Greet',
      method: HttpMethod.post,
      path: '/greetings/:name',
      incoming: RequestContract<String>(name: 'IncomingGreet', read: readName),
      authentication: Authentication.none,
      idempotency: Idempotency.notApplicable(reason: 'a greeting changes nothing'),
      responses: {204: ResponseSpec.empty()},
    );
    final strict = HandlerProbe(undocumented, GreetHandler(log));
    await expectLater(strict.send(MkRequest.post('/greetings/nobody')), throwsA(isA<TestFailure>()));
    final relaxed = HandlerProbe(undocumented, GreetHandler(log), strict: false);
    expect(await relaxed.send(MkRequest.post('/greetings/nobody')), hasStatus(404));
  });

  test('lastContext is null before the first run', () {
    expect(probe.lastContext, isNull);
  });

  test('run calls handle with the incoming value and no request', () async {
    final reply = await probe.run('ada');
    expect(reply, isA<Reply>());
    expect(log, ['run_1 anonymous greets ada']);
    expect(probe.lastContext?.requestId, 'run_1');
    expect(probe.lastContext?.endpoint, same(greet));
  });

  test('run gives the identity to the context', () async {
    await probe.run(
      'ada',
      identity: const Identity(subject: 'ops', issuer: 'test', kind: CredentialKind.user),
    );
    await probe.run('bob');
    expect(log, ['run_1 ops greets ada', 'run_2 anonymous greets bob']);
  });

  test('run follows the RETRIEVE phase of a ResourceHandler, as the engine does', () async {
    final probe = HandlerProbe(greet, const GreetingHandler());
    Future<int?> status(String name) async => switch (await probe.run(name)) {
      Respond(:final status) => status,
      Reject(:final issues) => issues.first.status,
    };
    expect(
      [
        for (final name in ['ada', 'bob', 'hidden', 'old', 'moved']) await status(name),
      ],
      [204, 201, 404, 410, 301],
    );
  });
}
