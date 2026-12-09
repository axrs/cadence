import 'dart:async';

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_lambda/cadence_lambda.dart';
import 'package:test/test.dart';

/// A client that gives the [events] one at a time, and records each step in [log]. After the last event, `next`
/// gives a `Fail`, so the loop stops.
final class ScriptedClient implements LambdaRuntimeClient {
  ScriptedClient(this.events, {this.deadline, this.traceId});

  final List<Object?> events;

  /// The deadline of each invocation. The default is one hour after `next`.
  final DateTime? deadline;

  /// The X-Ray trace header of each invocation.
  final String? traceId;

  final log = <String>[];
  final errors = <LambdaError>[];
  final streamed = <List<int>>[];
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
        deadline: deadline ?? DateTime.now().toUtc().add(const Duration(hours: 1)),
        functionArn: 'arn:test',
        payload: events[_count - 1],
        traceId: traceId,
      ),
    );
  }

  @override
  Future<Checked<void>> respond(String requestId, Object? payload) async {
    log.add('respond: $requestId $payload');
    return Checked.ok;
  }

  @override
  Future<Checked<void>> stream(String requestId, Stream<List<int>> body, {required String contentType}) async {
    final List<int> bytes;
    try {
      bytes = await body.fold<List<int>>([], (all, chunk) => all..addAll(chunk));
    } on Object catch (error) {
      // As the HTTP client: a failed body stops the request, and gives a `Fail`.
      log.add('stream failed: $requestId');
      return Fail(Issues.single(const Unavailable(), hint: Because('the body failed: $error')));
    }
    log.add('stream: $requestId $contentType ${bytes.length}');
    streamed.add(bytes);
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

/// A client whose Runtime API refuses each streamed response.
final class _RefusingClient extends ScriptedClient {
  _RefusingClient(super.events);

  @override
  Future<Checked<void>> stream(String requestId, Stream<List<int>> body, {required String contentType}) async =>
      Fail(Issues.single(const Unavailable(), hint: const Because('POST gave 500')));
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
  });

  test('the error of a Fail of handle has its issues, and the error of a throw has its stack trace', () async {
    final client = ScriptedClient([
      {'say': 'fail'},
      {'say': 'throw'},
    ]);
    await LambdaRuntime(client).serveInvocations<List<String>>(init: () => Pass(client.log), handle: echo);
    expect(client.errors.first.message, 'cadence.malformed at /body: a bad event');
    expect(client.errors[1].message, contains('broken'));
    expect(client.errors[1].stackTrace, isNotEmpty);
  });

  test('a streamed body that fails does not stop the loop, and its work after the response runs', () async {
    final client = ScriptedClient([{}, {}]);
    final after = <String>[];
    Stream<List<int>> broken() async* {
      yield [1, 2, 3];
      throw StateError('cursor failed');
    }

    final result = await LambdaRuntime(client).serveInvocations<void>(
      init: () => Checked.ok,
      handle: (_, invocation) async => Pass(
        LambdaReply.streamed(
          invocation.requestId == 'inv_1' ? broken() : Stream.value([4]),
          contentType: 'text/plain',
          afterResponse: () async => after.add(invocation.requestId),
        ),
      ),
    );
    expect(client.log, [
      'next: inv_1',
      'stream failed: inv_1',
      'next: inv_2',
      'stream: inv_2 text/plain 1',
      'next: none',
    ]);
    expect(after, ['inv_1', 'inv_2']);
    expect((result as Fail).issues.single.hint, isA<Because>().having((b) => b.reason, 'reason', 'no more events'));
  });

  test('a failure of the Runtime API in a stream stops the loop', () async {
    final client = _RefusingClient([{}, {}]);
    final result = await LambdaRuntime(client).serveInvocations<void>(
      init: () => Checked.ok,
      handle: (_, _) async => Pass(LambdaReply.streamed(Stream.value([1]), contentType: 'text/plain')),
    );
    expect(client.log, ['next: inv_1']);
    expect((result as Fail).issues.single.kind, isA<Unavailable>());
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
          Issues.of(Issue(const Required()), rest: [Issue(const Unavailable(), hint: const Because('no database'))]),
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
    final runtime = LambdaRuntime.fromEnvironment(environment: const {});
    expect(runtime.client, isNull);
    final result = await runtime.serveInvocations<void>(
      init: () => Checked.ok,
      handle: (_, _) async => const Pass(LambdaReply(null)),
    );
    expect('${(result as Fail).issues.single.hint}', contains('AWS_LAMBDA_RUNTIME_API'));
    expect(
      LambdaRuntime.fromEnvironment(environment: const {'AWS_LAMBDA_RUNTIME_API': '127.0.0.1:9001'}).client,
      isNotNull,
    );
  });
  group('deadline and trace', () {
    const xray = 'Root=1-5759e988-bd862e3fe1be46a994272793;Parent=53995c3f42cd8ad8;Sampled=1';

    test('Invocation.meta gives the deadline and the X-Ray id to the request of the core', () {
      final deadline = DateTime.utc(2030);
      final invocation = Invocation(
        requestId: 'inv_1',
        deadline: deadline,
        functionArn: 'arn:test',
        payload: const {'a': 1},
        traceId: xray,
      );
      final meta = invocation.meta(source: 'lambda:apigw-v2', clientIp: '10.0.0.1');
      expect((meta.requestId, meta.deadline, meta.traceId), ('inv_1', deadline, xray));
      expect((meta.source, meta.clientIp), ('lambda:apigw-v2', '10.0.0.1'));
      expect(meta.raw, {'a': 1});
      expect(SpanContext.traceIdOf(meta.traceId), '5759e988bd862e3fe1be46a994272793');
    });

    test('handle and the work after the response see the invocation and its trace id', () async {
      final client = ScriptedClient([{}], traceId: xray);
      final seen = <String?>[];
      await LambdaRuntime(client).serveInvocations<void>(
        init: () => Checked.ok,
        handle: (_, invocation) async {
          seen.add(LambdaRuntime.current?.requestId);
          await Future<void>.delayed(.zero);
          seen.add(LambdaRuntime.traceId(environment: const {}));
          return Pass(
            LambdaReply(null, afterResponse: () async => seen.add(LambdaRuntime.traceId(environment: const {}))),
          );
        },
      );
      expect(seen, ['inv_1', xray, xray]);
      expect(LambdaRuntime.current, isNull);
      expect(LambdaRuntime.traceId(environment: const {'_X_AMZN_TRACE_ID': 'Root=1-x'}), 'Root=1-x');
      expect(LambdaRuntime.traceId(environment: const {}), isNull);
    });

    test('the loop stops to wait for the work after the response at the margin before the deadline', () async {
      final near = DateTime.now().toUtc().add(LambdaRuntime.afterResponseMargin + const Duration(milliseconds: 100));
      final client = ScriptedClient([{}, {}], deadline: near);
      final never = Completer<void>();
      final watch = Stopwatch()..start();
      final result = await LambdaRuntime(client).serveInvocations<void>(
        init: () => Checked.ok,
        handle: (_, _) async => Pass(LambdaReply(null, afterResponse: () => never.future)),
      );
      expect(result, isA<Fail<void>>());
      expect(client.log, ['next: inv_1', 'respond: inv_1 null', 'next: inv_2', 'respond: inv_2 null', 'next: none']);
      expect(watch.elapsed, lessThan(const Duration(seconds: 2)));
    });

    test('a work after the response that throws does not stop the loop', () async {
      final client = ScriptedClient([{}, {}]);
      final result = await LambdaRuntime(client).serveInvocations<void>(
        init: () => Checked.ok,
        handle: (_, _) async => Pass(LambdaReply(null, afterResponse: () async => throw StateError('late'))),
      );
      expect(result, isA<Fail<void>>());
      expect(client.log.last, 'next: none');
      expect(client.log.where((line) => line.startsWith('respond')), hasLength(2));
    });
  });
}
