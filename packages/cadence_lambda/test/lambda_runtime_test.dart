import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_lambda/cadence_lambda.dart';
import 'package:test/test.dart';

/// A client that gives the [events] one at a time, and records each step in [log]. After the last event, `next`
/// gives a `Fail`, so the loop stops.
final class ScriptedClient implements LambdaRuntimeClient {
  ScriptedClient(this.events);

  final List<Object?> events;
  final log = <String>[];
  final errors = <LambdaError>[];
  var _count = 0;

  @override
  Future<Checked<Invocation>> next() async {
    if (_count == events.length) {
      log.add('next: none');
      return Fail(Issues.single(const Unavailable(), hint: const Because('no more events')));
    }
    final id = 'inv_${++_count}';
    log.add('next: $id');
    return Pass(
      Invocation(
        requestId: id,
        deadline: DateTime.utc(2026, 12, 9, 10),
        functionArn: 'arn:test',
        payload: events[_count - 1],
      ),
    );
  }

  @override
  Future<Checked<void>> respond(String requestId, Object? payload) async {
    log.add('respond: $requestId $payload');
    return Checked.ok;
  }

  @override
  Future<Checked<void>> error(String requestId, LambdaError error) async {
    log.add('error: $requestId ${error.type}');
    errors.add(error);
    return Checked.ok;
  }

  @override
  Future<Checked<void>> initError(LambdaError error) async {
    log.add('init error: ${error.type}');
    errors.add(error);
    return Checked.ok;
  }
}

/// Echoes the `say` of each event. The `say` values `fail` and `throw` fail.
Future<Checked<LambdaReply>> echo(List<String> log, Invocation invocation) async => switch (invocation.event?['say']) {
  'fail' => Fail(Issues.single(const Malformed('event'), hint: const Because('a bad event'))),
  'throw' => throw StateError('broken'),
  final say => Pass(LambdaReply({'said': say}, afterResponse: () async => log.add('after: $say'))),
};

void main() {
  test('answers each invocation, runs the work after the response, and stops when the Runtime API fails', () async {
    final client = ScriptedClient([
      {'say': 'a'},
      {'say': 'b'},
    ]);
    var inits = 0;
    final result = await LambdaRuntime(client).serveInvocations<List<String>>(
      init: () {
        inits++;
        return Pass(client.log);
      },
      handle: echo,
    );
    expect(inits, 1);
    expect(client.log, [
      'next: inv_1',
      'respond: inv_1 {said: a}',
      'after: a',
      'next: inv_2',
      'respond: inv_2 {said: b}',
      'after: b',
      'next: none',
    ]);
    expect((result as Fail).issues.single.kind, isA<Unavailable>());
  });

  test('a Fail of handle goes to the error of the invocation, and the loop goes on', () async {
    final client = ScriptedClient([
      {'say': 'fail'},
      {'say': 'throw'},
      {'say': 'c'},
    ]);
    await LambdaRuntime(client).serveInvocations<List<String>>(init: () => Pass(client.log), handle: echo);
    expect(client.log, [
      'next: inv_1',
      'error: inv_1 Runtime.InvocationError',
      'next: inv_2',
      'error: inv_2 Runtime.Unexpected',
      'next: inv_3',
      'respond: inv_3 {said: c}',
      'after: c',
      'next: none',
    ]);
    expect(client.errors.first.message, 'cadence.malformed at /body: a bad event');
    expect(client.errors[1].message, contains('broken'));
    expect(client.errors[1].stackTrace, isNotEmpty);
  });

  test('work after the response that throws does not stop the loop', () async {
    final client = ScriptedClient([{}, {}]);
    await LambdaRuntime(client).serveInvocations<void>(
      init: () => Checked.ok,
      handle: (_, _) async => Pass(LambdaReply(null, afterResponse: () async => throw StateError('late'))),
    );
    expect(client.log.where((line) => line.startsWith('respond')), hasLength(2));
  });

  group('init', () {
    test('a Fail goes to /init/error with every issue, and no invocation runs', () async {
      final client = ScriptedClient([{}]);
      final result = await LambdaRuntime(client).serveInvocations<void>(
        init: () => Fail(
          Issues.of(Issue(const Required()), [Issue(const Unavailable(), hint: const Because('no database'))]),
        ),
        handle: (_, _) async => const Pass(LambdaReply(null)),
      );
      expect(client.log, ['init error: Runtime.InitError']);
      expect(client.errors.single.message.split('\n'), [
        startsWith(Required.info.code),
        '${Unavailable.info.code}: no database',
      ]);
      expect((result as Fail).issues, hasLength(2));
    });

    test('an init that throws goes to /init/error with the stack trace', () async {
      final client = ScriptedClient([{}]);
      final result = await LambdaRuntime(client).serveInvocations<void>(
        init: () => throw StateError('no config'),
        handle: (_, _) async => const Pass(LambdaReply(null)),
      );
      expect(client.log, ['init error: Runtime.InitError']);
      expect(client.errors.single.message, contains('no config'));
      expect(client.errors.single.stackTrace, isNotEmpty);
      expect((result as Fail).issues.single.kind, isA<Unexpected>());
    });
  });

  test('fromEnvironment with no AWS_LAMBDA_RUNTIME_API gives a Fail and does not throw', () async {
    final runtime = LambdaRuntime.fromEnvironment(const {});
    expect(runtime.client, isNull);
    final result = await runtime.serveInvocations<void>(
      init: () => Checked.ok,
      handle: (_, _) async => const Pass(LambdaReply(null)),
    );
    expect('${(result as Fail).issues.single.hint}', contains('AWS_LAMBDA_RUNTIME_API'));
    expect(LambdaRuntime.fromEnvironment(const {'AWS_LAMBDA_RUNTIME_API': '127.0.0.1:9001'}).client, isNotNull);
  });
}
