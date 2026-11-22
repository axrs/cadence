import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_lambda/cadence_lambda.dart';
import 'package:cadence_lambda/src/response_stream.dart' show httpIntegrationStream;
import 'package:test/test.dart';

import 'api_gateway_v2_format_test.dart' show echoApp, v2Event;
import 'lambda_runtime_test.dart' show ScriptedClient;

/// Splits a streamed response at the 8 null bytes: the prelude as JSON, and the bytes of the body.
(Map<String, Object?>, List<int>) split(List<int> bytes) {
  for (var i = 0; i + 8 <= bytes.length; i++) {
    if (bytes.skip(i).take(8).every((byte) => byte == 0)) {
      return (jsonDecode(utf8.decode(bytes.sublist(0, i))) as Map<String, Object?>, bytes.sublist(i + 8));
    }
  }
  throw StateError('The stream has no delimiter.');
}

void main() {
  group('httpIntegrationStream', () {
    test('gives the prelude, 8 null bytes and the body, with the cookies apart', () async {
      final response = RawResponse(
        status: 201,
        headers: Headers.of({
          'set-cookie': ['a=1', 'b=2'],
          'x-many': ['1', '2'],
        }),
        body: EncodedBody.bytes(utf8.encode('{"ok":true}'), contentType: 'application/json'),
      );
      final bytes = await httpIntegrationStream(response).expand((chunk) => chunk).toList();
      final (prelude, body) = split(bytes);
      expect(prelude, {
        'statusCode': 201,
        'headers': {'x-many': '1,2', 'content-type': 'application/json'},
        'cookies': ['a=1', 'b=2'],
      });
      expect(utf8.decode(body), '{"ok":true}');
    });

    test('an empty body gives only the prelude and the delimiter', () async {
      const response = RawResponse(status: 204, headers: Headers.empty(), body: .empty);
      final chunks = await httpIntegrationStream(response).toList();
      expect(chunks.last, List.filled(8, 0));
      expect(jsonDecode(utf8.decode(chunks.first)), {'statusCode': 204, 'headers': <String, Object?>{}});
    });

    test('gives each chunk of a stream body when the body gives it', () async {
      final source = StreamController<List<int>>();
      final response = RawResponse(
        status: 200,
        headers: const Headers.empty(),
        body: EncodedBody.stream(source.stream, contentType: 'application/x-ndjson'),
      );
      final got = <List<int>>[];
      final done = httpIntegrationStream(response).listen(got.add).asFuture<void>();
      await pumpEventQueue();
      expect(got, hasLength(2), reason: 'The prelude and the delimiter come before the body.');
      source.add(utf8.encode('{"n":1}\n'));
      await pumpEventQueue();
      expect(utf8.decode(got.last), '{"n":1}\n');
      await source.close();
      await done;
    });
  });

  group('LambdaRuntime.serve with InvokeMode.responseStream', () {
    test('streams each response as an HTTP integration response', () async {
      final client = ScriptedClient([v2Event()]);
      await LambdaRuntime(client).serve(init: () => Pass(echoApp()), invokeMode: .responseStream);
      expect(client.log, ['next: inv_1', startsWith('stream: inv_1 $httpIntegrationResponseType '), 'next: none']);
      final (prelude, body) = split(client.streamed.single);
      expect(prelude['statusCode'], 200);
      expect(prelude['cookies'], ['a=1', 'b=2']);
      expect(jsonDecode(utf8.decode(body)), containsPair('name', 'ann'));
    });

    test('the default mode stays buffered', () async {
      final client = ScriptedClient([v2Event()]);
      await LambdaRuntime(client).serve(init: () => Pass(echoApp()));
      expect(client.log[1], startsWith('respond: inv_1 {statusCode: 200'));
    });
  });

  group('HttpLambdaRuntimeClient.stream', () {
    late HttpServer server;
    late HttpLambdaRuntimeClient client;
    late List<({HttpHeaders headers, List<int> body})> got;

    setUp(() async {
      got = [];
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      // The test server answers each request on its own. The stream does not wait for the answer.
      // ignore: avoid-passing-async-when-sync-expected
      server.listen((request) async {
        try {
          final body = await request.expand((chunk) => chunk).toList();
          got.add((headers: request.headers, body: body));
          request.response.statusCode = request.uri.path.contains('refused') ? 400 : HttpStatus.accepted;
          await request.response.close();
        } on Object {
          // The client stopped the request.
        }
      });
      client = HttpLambdaRuntimeClient('127.0.0.1:${server.port}');
    });

    tearDown(() async {
      client.close();
      await server.close(force: true);
    });

    test('posts the body in chunks with the response mode streaming', () async {
      final result = await client.stream(
        'inv_1',
        Stream.fromIterable([utf8.encode('ab'), utf8.encode('cd')]),
        contentType: httpIntegrationResponseType,
      );
      expect(result, isA<Pass<void>>());
      final (:headers, :body) = got.single;
      expect(headers.value('lambda-runtime-function-response-mode'), 'streaming');
      expect(headers.chunkedTransferEncoding, isTrue);
      expect(headers.value('content-type'), httpIntegrationResponseType);
      expect(utf8.decode(body), 'abcd');
    });

    test('a status that is not 202 gives a Fail', () async {
      final result = await client.stream('refused', Stream.value([1]), contentType: 'text/plain');
      expect((result as Fail).issues.single.kind, isA<Unavailable>());
    });

    test('a body that fails stops the request and gives a Fail', () async {
      final result = await client.stream(
        'inv_1',
        Stream<List<int>>.error(StateError('broken')),
        contentType: 'text/plain',
      );
      expect((result as Fail).issues.single.hint, isA<Because>());
    });
  });
}
