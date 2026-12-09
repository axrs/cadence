import 'dart:convert';
import 'dart:io';

import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_lambda/cadence_lambda.dart';
import 'package:test/test.dart';

/// The single issue of a `Fail`.
Issue only(Checked<Object?> checked) => (checked as Fail).issues.single;

/// A request that the stub got.
typedef Got = ({String method, String path, String? errorType, String body});

void main() {
  late HttpServer server;
  late HttpLambdaRuntimeClient client;
  late List<Got> got;
  late Future<void> Function(HttpRequest request) answer;

  setUp(() async {
    got = [];
    answer = (request) async => request.response.statusCode = HttpStatus.accepted;
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    // The test server answers each request on its own. The stream does not wait for the answer.
    // ignore: avoid-passing-async-when-sync-expected
    server.listen((request) async {
      got.add((
        method: request.method,
        path: request.uri.path,
        errorType: request.headers.value('lambda-runtime-function-error-type'),
        body: await utf8.decodeStream(request),
      ));
      await answer(request);
      await request.response.close();
    });
    client = HttpLambdaRuntimeClient('127.0.0.1:${server.port}');
  });

  tearDown(() async {
    client.close();
    await server.close(force: true);
  });

  void invocation(Object body, {Map<String, String> headers = const {}}) {
    answer = (request) async {
      request.response.headers
        ..set('lambda-runtime-aws-request-id', 'inv_1')
        ..set('lambda-runtime-deadline-ms', '1796000000000')
        ..set('lambda-runtime-invoked-function-arn', 'arn:aws:lambda:ap-southeast-2:1:function:shop')
        ..set('lambda-runtime-trace-id', 'Root=1-5759e988-bd862e3fe1be46a994272793;Sampled=1');
      headers.forEach(request.response.headers.set);
      request.response.write(body);
    };
  }

  group('next', () {
    test('gets the invocation with its headers and its event', () async {
      invocation('{"rawPath": "/hello"}');
      final next = (await client.next()).valueOrNull!;
      expect(got.single, (method: 'GET', path: '/2018-06-01/runtime/invocation/next', errorType: null, body: ''));
      expect(
        (next.requestId, next.deadline),
        ('inv_1', DateTime.fromMillisecondsSinceEpoch(1796000000000, isUtc: true)),
      );
      expect(next.functionArn, 'arn:aws:lambda:ap-southeast-2:1:function:shop');
      expect(next.traceId, startsWith('Root=1-5759e988'));
      expect(next.event, {'rawPath': '/hello'});
    });

    test('an event that is a JSON list gives no event', () async {
      invocation('[1, 2]');
      expect((await client.next()).valueOrNull!.event, isNull);
    });

    test('an event that is not JSON gives no event, and keeps the invocation', () async {
      invocation('not json');
      final next = (await client.next()).valueOrNull!;
      expect((next.payload, next.event, next.requestId), (null, null, 'inv_1'));
    });

    test('an answer with no request id gives a Fail', () async {
      answer = (request) async => request.response.write('{}');
      expect(await client.next(), isA<Fail<Invocation>>());
    });

    test('a status that is not 200 gives Unavailable', () async {
      answer = (request) async => request.response.statusCode = 500;
      final failed = await client.next();
      expect(only(failed).kind, isA<Unavailable>());
      expect('${only(failed).hint}', contains('gave 500'));
    });

    test('a Runtime API that does not answer gives Unavailable, and the client does not throw', () async {
      await server.close(force: true);
      expect(only(await client.next()).kind, isA<Unavailable>());
    });
  });

  group('the posts', () {
    test('respond posts the payload as JSON', () async {
      expect(await client.respond('inv/1', {'statusCode': 200}), isA<Pass<void>>());
      expect(got.single.path, '/2018-06-01/runtime/invocation/inv%2F1/response');
      expect(jsonDecode(got.single.body), {'statusCode': 200});
    });

    test('error and initError post the error with its type in the header', () async {
      const failure = LambdaError('Runtime.InitError', 'App.build failed', stackTrace: ['line 1']);
      expect(await client.error('inv_1', failure), isA<Pass<void>>());
      expect(await client.initError(failure), isA<Pass<void>>());
      expect(got.map((post) => (post.path, post.errorType)), [
        ('/2018-06-01/runtime/invocation/inv_1/error', 'Runtime.InitError'),
        ('/2018-06-01/runtime/init/error', 'Runtime.InitError'),
      ]);
      expect(jsonDecode(got.last.body), {
        'errorType': 'Runtime.InitError',
        'errorMessage': 'App.build failed',
        'stackTrace': ['line 1'],
      });
    });

    test('a status that is not 202, or a payload that is not JSON, gives Unavailable', () async {
      answer = (request) async => request.response.statusCode = HttpStatus.requestEntityTooLarge;
      expect('${only(await client.respond('inv_1', 'x')).hint}', contains('gave 413'));
      expect('${only(await client.respond('inv_1', Object())).hint}', contains('not JSON'));
    });
  });
}
