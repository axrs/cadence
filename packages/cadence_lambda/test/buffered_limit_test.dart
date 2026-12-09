import 'dart:convert';

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_lambda/cadence_lambda.dart';
import 'package:test/test.dart';

import 'api_gateway_v2_format_test.dart' show v2Event;
import 'lambda_runtime_test.dart' show ScriptedClient;

Checked<Map<String, Object?>> readSize(RequestReader r) {
  final size = r.path('size', const TextRule());
  return r.build(() => {'size': size.value});
}

/// Answers with a text of the number of bytes in the path.
final class SizedHandler extends ActionHandler<Map<String, Object?>> {
  SizedHandler(Object? _);

  @override
  Future<Reply> handle(Map<String, Object?> incoming, RequestContext ctx) async {
    final size = int.parse(incoming['size']! as String);
    return Reply.ok(RawPayload(EncodedBody.bytes(List.filled(size, 0x61), contentType: 'text/plain')));
  }
}

App<Object?, Object?> sizedApp() => App.build<Object?, Object?>(
  routes: [
    const Route<Object?, Object?>.of(
      Endpoint<Map<String, Object?>>(
        name: 'Sized',
        method: HttpMethod.get,
        path: '/sized/:size',
        incoming: RequestContract<Map<String, Object?>>(name: 'IncomingSized', read: readSize),
        authentication: .none,
        responses: {},
      ),
      SizedHandler.new,
    ),
  ],
  root: null,
  work: const UnitOfWork.none(reason: 'a test of the Lambda payload limit'),
  observability: Observability(logs: LogPolicy.json(write: (_) {}, summary: false)),
).valueOrNull!;

Future<Map<String, Object?>> answerOf(int size) async {
  final reply = await LambdaRuntime.answer(
    sizedApp(),
    EventFormats.auto(),
    Invocation(
      requestId: 'inv_1',
      deadline: DateTime.utc(2030),
      functionArn: 'arn:test',
      payload: v2Event(path: '/sized/$size', query: ''),
    ),
  );
  return ((reply as Pass<LambdaReply>).value as BufferedReply).payload! as Map<String, Object?>;
}

void main() {
  const limit = LambdaRuntime.bufferedPayloadLimit;

  test('a buffered response that fits the payload limit goes as it is', () async {
    final payload = await answerOf(limit - 4096);
    expect(payload['statusCode'], 200);
    expect((payload['body']! as String).length, limit - 4096);
  });

  group('a buffered response larger than the limit', () {
    late Map<String, Object?> payload;
    late Map<String, Object?> headers;
    late Map<String, Object?> problem;
    setUp(() async {
      payload = await answerOf(limit + 1);
      headers = payload['headers']! as Map<String, Object?>;
      problem = jsonDecode(payload['body']! as String) as Map<String, Object?>;
    });

    test('becomes a 413 problem before a byte is sent', () {
      expect((payload['statusCode'], headers['content-type']), (413, 'application/problem+json'));
      expect((problem['status'], problem['requestId']), (413, headers['x-request-id']));
    });

    test('has the issue of the limit, with a hint to stream the response', () {
      final issue = (problem['issues']! as List<Object?>).single! as Map<String, Object?>;
      expect(issue['code'], 'cadence.response_too_large');
      expect(issue['params'], {'limit': limit});
      expect((issue['hint']! as Map<String, Object?>)['because'], contains('InvokeMode.responseStream'));
    });
  });

  test('with InvokeMode.responseStream, a large response streams', () async {
    final client = ScriptedClient([v2Event(path: '/sized/${limit + 1}', query: '')]);
    await LambdaRuntime(client).serve(init: () => Pass(sizedApp()), invokeMode: .responseStream);
    expect(client.streamed.single.length, greaterThan(limit));
  });
}
