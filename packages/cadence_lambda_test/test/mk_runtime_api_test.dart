import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_lambda/cadence_lambda.dart';
import 'package:cadence_lambda_test/cadence_lambda_test.dart';
import 'package:test/test.dart';

/// Answers each event with its `say`. An event that is not an object goes to `/invocation/{id}/error`.
Future<Checked<LambdaReply>> echo(List<String> after, Invocation invocation) async => switch (invocation.event) {
  final event? => Pass(
    LambdaReply({'said': event['say']}, afterResponse: () async => after.add('after ${invocation.requestId}')),
  ),
  null => Fail(Issues.single(const Malformed('event'), hint: const Because('The event is not an object.'))),
};

void main() {
  group('the sequence diagram of the loop (07)', () {
    group('with two invocations', () {
      late MkRuntimeApi api;
      late List<String> after;
      late int inits;
      late Checked<void> result;
      setUp(() async {
        api = MkRuntimeApi()
          ..enqueue({'say': 'a'})
          ..enqueue({'say': 'b'});
        after = <String>[];
        inits = 0;
        result = await LambdaRuntime(api).serveInvocations<List<String>>(
          init: () {
            inits++;
            return Pass(after);
          },
          handle: echo,
        );
      });

      test('init runs one time, and the loop ends with a Fail when no event is left', () {
        expect((inits, api.pending), (1, 0));
        expect(result, isA<Fail<void>>());
      });

      test('each invocation is next, then response', () {
        expect(api.log, [
          'GET /invocation/next',
          'POST /invocation/request-1/response',
          'GET /invocation/next',
          'POST /invocation/request-2/response',
          'GET /invocation/next',
        ]);
      });

      test('the work after the response runs for each invocation', () {
        expect(after, ['after request-1', 'after request-2']);
      });

      test('the responses come in the sequence of the invocations', () {
        expect(api.takeResponse(), isA<Pass<Map<String, Object?>>>().having((p) => p.value, 'value', {'said': 'a'}));
        expect((api.takeResponse() as Pass<Map<String, Object?>>).value, {'said': 'b'});
        expect(api.takeResponse(), isA<Fail<Map<String, Object?>>>());
      });
    });

    test('an event that the handle cannot decode goes to /invocation/{id}/error, and the loop goes on', () async {
      final api = MkRuntimeApi()
        ..enqueue('not an object', requestId: 'bad')
        ..enqueue({'say': 'ok'}, requestId: 'good');
      final after = <String>[];
      await LambdaRuntime(api).serveInvocations<List<String>>(init: () => Pass(after), handle: echo);

      expect(api.log, [
        'GET /invocation/next',
        'POST /invocation/bad/error',
        'GET /invocation/next',
        'POST /invocation/good/response',
        'GET /invocation/next',
      ]);
      final error = (api.takeError() as Pass<LambdaError>).value;
      expect(error.type, 'Runtime.InvocationError');
      expect(error.message, '${Malformed.info.code} at /body: The event is not an object.');
      expect((api.takeResponse() as Pass<Map<String, Object?>>).value, {'said': 'ok'});
    });

    test('an init failure goes to /init/error with every issue, and no invocation runs', () async {
      final api = MkRuntimeApi()..enqueue({'say': 'never'});
      final result = await LambdaRuntime(api).serveInvocations<void>(
        init: () => Fail(
          Issues.single(const Unavailable(), hint: const Because('no database')) +
              Issues.single(const Unavailable(), hint: const Because('no queue')),
        ),
        handle: (_, _) async => const Pass(LambdaReply(null)),
      );

      expect(api.log, ['POST /init/error']);
      expect(api.pending, 1);
      final error = (api.takeInitError() as Pass<LambdaError>).value;
      expect(error.type, 'Runtime.InitError');
      expect(error.message.split('\n'), [
        '${Unavailable.info.code}: no database',
        '${Unavailable.info.code}: no queue',
      ]);
      expect((result as Fail<void>).issues, hasLength(2));
    });

    test('each invocation has its deadline and its X-Ray trace header', () async {
      final api = MkRuntimeApi()..enqueue({}, timeout: const Duration(seconds: 30), traceId: 'Root=1-a');
      final seen = <Invocation>[];
      final start = DateTime.now().toUtc();
      await LambdaRuntime(api).serveInvocations<void>(
        init: () => Checked.ok,
        handle: (_, invocation) async {
          seen.add(invocation);
          return Pass(LambdaReply(LambdaRuntime.traceId(environment: const {})));
        },
      );

      final invocation = seen.single;
      expect(invocation.functionArn, startsWith('arn:aws:lambda:'));
      expect(invocation.deadline.difference(start), greaterThanOrEqualTo(const Duration(seconds: 30)));
      expect(invocation.deadline.difference(start), lessThan(const Duration(seconds: 31)));
      expect(api.takePayload(), isA<Pass<Object?>>().having((p) => p.value, 'value', 'Root=1-a'));
    });
  });

  group('MkRuntimeApi', () {
    test('a payload that is not JSON gives a Fail, as the real client does', () async {
      final api = MkRuntimeApi();
      final result = await api.respond('request-1', Object());
      expect((result as Fail<void>).issues.single.kind, isA<Malformed>());
      expect(api.takePayload(), isA<Fail<Object?>>());
    });

    test('a payload that is not an object gives a Fail from takeResponse', () async {
      final api = MkRuntimeApi();
      await api.respond('request-1', [1, 2]);
      expect(api.takeResponse(), isA<Fail<Map<String, Object?>>>());
    });

    test('the event is a copy, so a later change to the map does not change the invocation', () async {
      final event = <String, Object?>{'say': 'a'};
      final api = MkRuntimeApi()..enqueue(event);
      event['say'] = 'b';
      final invocation = (await api.next() as Pass<Invocation>).value;
      expect(invocation.event, {'say': 'a'});
      expect(await api.next(), isA<Fail<Invocation>>());
      expect(api.takeError(), isA<Fail<LambdaError>>());
      expect(api.takeInitError(), isA<Fail<LambdaError>>());
    });

    test('a streamed response keeps its content type and every byte', () async {
      final api = MkRuntimeApi();
      await api.stream(
        'request-1',
        Stream.fromIterable([
          const [1, 2],
          const [3],
        ]),
        contentType: 'text/plain',
      );
      expect(api.log, ['POST /invocation/request-1/response']);
      final (:requestId, :contentType, :bytes) = (api.takeStream() as Pass<StreamedResponse>).value;
      expect((requestId, contentType), ('request-1', 'text/plain'));
      expect(bytes, [1, 2, 3]);
      expect(api.takeStream(), isA<Fail<StreamedResponse>>());
    });

    test('a streamed response with a failed body gives a Fail', () async {
      final failed = await MkRuntimeApi().stream(
        'request-2',
        Stream.error(StateError('broken')),
        contentType: 'text/plain',
      );
      expect((failed as Fail<void>).issues.single.kind, isA<Unavailable>());
    });
  });
}
