import 'dart:convert';

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_lambda/cadence_lambda.dart';
import 'package:test/test.dart';

/// Answers with the parts of the request that the event gave, as JSON, and with two cookies.
final class EchoHandler extends ActionHandler<Map<String, Object?>> {
  EchoHandler(Object? _);

  @override
  Future<Reply> handle(Map<String, Object?> incoming, RequestContext ctx) async => Reply.ok(
    RawPayload(EncodedBody.bytes(utf8.encode(jsonEncode(incoming)), contentType: 'application/json')),
    headers: Headers.of({
      'set-cookie': ['a=1', 'b=2'],
      'x-many': ['1', '2'],
    }),
  );
}

/// Answers with three bytes that are not text.
final class BytesHandler extends ActionHandler<Map<String, Object?>> {
  BytesHandler(Object? _);

  @override
  Future<Reply> handle(Map<String, Object?> incoming, RequestContext ctx) async =>
      const Reply.ok(RawPayload(EncodedBody.bytes([0, 1, 255], contentType: 'application/octet-stream')));
}

Checked<Map<String, Object?>> readEcho(RequestReader r) {
  final name = r.path('name', const TextRule());
  final q = r.query('q', const TextRule());
  final tag = r.header('x-tag', const TextRule());
  final session = r.cookie('session', const TextRule());
  return r.build(() => {'name': name.value, 'q': q.value, 'tag': tag.value, 'session': session.value});
}

Checked<Map<String, Object?>> readNothing(RequestReader r) => r.build(() => const {});

App<Object?, Object?> echoApp() => App.build<Object?, Object?>(
  routes: [
    const Route<Object?, Object?>.of(
      Endpoint<Map<String, Object?>>(
        name: 'Echo',
        method: HttpMethod.get,
        path: '/echo/:name',
        incoming: RequestContract<Map<String, Object?>>(name: 'IncomingEcho', read: readEcho),
        authentication: .none,
        responses: {},
      ),
      EchoHandler.new,
    ),
    const Route<Object?, Object?>.of(
      Endpoint<Map<String, Object?>>(
        name: 'Bytes',
        method: HttpMethod.get,
        path: '/bytes',
        incoming: RequestContract<Map<String, Object?>>(name: 'IncomingBytes', read: readNothing),
        authentication: .none,
        responses: {},
      ),
      BytesHandler.new,
    ),
  ],
  root: null,
  work: const UnitOfWork.none(reason: 'a test of the Lambda formats'),
  observability: Observability(logs: LogPolicy.json(write: (_) {}, summary: false)),
).valueOrNull!;

final invocation = Invocation(
  requestId: 'inv_1',
  deadline: DateTime.utc(2030),
  functionArn: 'arn:test',
  payload: null,
  traceId: 'Root=1-5759e988-bd862e3fe1be46a994272793',
);

/// An HTTP API event of payload 2.0, as in the AWS documentation.
Map<String, Object?> v2Event({
  String method = 'GET',
  String path = '/echo/ann',
  String query = 'q=1',
  Map<String, Object?> headers = const {'x-tag': 'blue', 'accept': 'application/json'},
  List<String>? cookies = const ['session=s1', 'theme=dark'],
  Object? body,
  bool base64 = false,
  Map<String, Object?>? pathParameters,
  Map<String, Object?>? authorizer,
  String stage = r'$default',
  String domain = 'id.execute-api.us-east-1.amazonaws.com',
}) => {
  'version': '2.0',
  'routeKey': r'$default',
  'rawPath': path,
  'rawQueryString': query,
  'cookies': ?cookies,
  'headers': headers,
  'requestContext': {
    'accountId': '123456789012',
    'apiId': 'api-id',
    'authorizer': ?authorizer,
    'domainName': domain,
    'http': {'method': method, 'path': path, 'protocol': 'HTTP/1.1', 'sourceIp': '192.0.2.1', 'userAgent': 'agent'},
    'requestId': 'id',
    'routeKey': r'$default',
    'stage': stage,
    'time': '12/Mar/2020:19:03:58 +0000',
    'timeEpoch': 1583348638390,
  },
  'body': ?body,
  'pathParameters': ?pathParameters,
  'isBase64Encoded': base64,
};

RawRequest decoded(Map<String, Object?> event) =>
    (const ApiGatewayV2Format().decode(invocation, event) as Pass<RawRequest>).value;

void main() {
  const format = ApiGatewayV2Format();

  group('recognises', () {
    test('an event of payload 2.0, and not another event', () {
      expect(format.recognises(v2Event()), isTrue);
      expect(format.recognises({'version': '1.0', 'httpMethod': 'GET'}), isFalse);
      expect(format.recognises({'version': '2.0'}), isFalse);
      expect(EventFormats.auto().of(v2Event()), isA<ApiGatewayV2Format>());
      expect(EventFormats.auto().of({'Records': <Object?>[]}), isNull);
    });
  });

  group('decode', () {
    test('takes the method, the path, the query, the headers and the cookies', () {
      final request = decoded(v2Event());
      expect((request.method, request.uri.path, request.uri.query), (HttpMethod.get, '/echo/ann', 'q=1'));
      expect(request.header('x-tag'), 'blue');
      expect(request.cookies, {'session': 's1', 'theme': 'dark'});
    });

    test('has no body', () async {
      expect((await decoded(v2Event()).body.bytes(limit: 10) as Pass).value, isEmpty);
    });

    test('gives the deadline, the request id, the X-Ray id and the source to the meta', () {
      final meta = decoded(v2Event()).meta;
      expect((meta.requestId, meta.deadline, meta.traceId), ('inv_1', DateTime.utc(2030), invocation.traceId));
      expect(meta.source, 'lambda:apigw-v2');
      expect(meta.raw, isA<Map<String, Object?>>());
    });

    test('the source of an event of a function URL is lambda:function-url', () {
      expect(decoded(v2Event(domain: 'abc.lambda-url.us-east-1.on.aws')).meta.source, 'lambda:function-url');
    });

    test('decodes a base64 body and a text body', () async {
      final binary = decoded(v2Event(body: base64Encode([0, 1, 255]), base64: true));
      expect((await binary.body.bytes(limit: 10) as Pass).value, [0, 1, 255]);
      final text = decoded(v2Event(body: 'héllo'));
      // The value is bytes, not decoded JSON.
      // ignore: prefer-correct-json-casts
      expect(utf8.decode((await text.body.bytes(limit: 10) as Pass).value as List<int>), 'héllo');
    });

    test('takes the path parameters and the JWT claims of the event', () {
      final request = decoded(
        v2Event(
          pathParameters: {'name': 'ann'},
          authorizer: {
            'jwt': {
              'claims': {'sub': 'user-1', 'scope': 'read'},
              'scopes': null,
            },
          },
        ),
      );
      expect(request.pathParameters, {'name': 'ann'});
      expect(request.principal?.subject, 'user-1');
      expect(request.principal?.claims, {'sub': 'user-1', 'scope': 'read'});
      expect(decoded(v2Event()).principal, isNull);
    });

    test('a named stage is the mount path', () {
      final request = decoded(v2Event(path: '/prod/echo/ann', stage: 'prod'));
      expect(request.meta.mountPath, '/prod');
      expect(request.routePath, '/echo/ann');
    });

    test('an event with a bad body or no method gives a Fail', () {
      final bad = format.decode(invocation, v2Event(body: 'not base64!', base64: true));
      expect((bad as Fail).issues.single.kind, isA<Malformed>());
      final event = v2Event()..remove('rawPath');
      expect(format.decode(invocation, event), isA<Fail<RawRequest>>());
    });
  });

  group('encode', () {
    test('puts Set-Cookie in cookies, joins other headers, and keeps a JSON body as text', () async {
      final response = RawResponse(
        status: 200,
        headers: Headers.of({
          'Set-Cookie': ['a=1', 'b=2'],
          'X-Many': ['1', '2'],
        }),
        body: EncodedBody.bytes(utf8.encode('{"a":1}'), contentType: 'application/json'),
      );
      final encoded = (await format.encode(const {}, response) as Pass<Map<String, Object?>>).value;
      expect(encoded, {
        'statusCode': 200,
        'headers': {'x-many': '1,2', 'content-type': 'application/json'},
        'cookies': ['a=1', 'b=2'],
        'body': '{"a":1}',
        'isBase64Encoded': false,
      });
    });

    Future<Map<String, Object?>> encode(EncodedBody body) async =>
        (await format.encode(const {}, RawResponse(status: 200, body: body)) as Pass<Map<String, Object?>>).value;

    test('gives a binary body as base64', () async {
      final cbor = await encode(const EncodedBody.bytes([0xa1, 0x01], contentType: 'application/cbor'));
      expect(cbor['isBase64Encoded'], isTrue);
      expect(base64Decode(cbor['body']! as String), [0xa1, 0x01]);
    });

    test('gives a compressed body as base64, with its encoding', () async {
      final gzip = await encode(const EncodedBody.bytes([1], contentType: 'text/plain', contentEncoding: 'gzip'));
      expect(gzip['isBase64Encoded'], isTrue);
      expect((gzip['headers']! as Map)['content-encoding'], 'gzip');
    });

    test('gives a stream body of text as one text', () async {
      final stream = await encode(
        EncodedBody.stream(Stream.fromIterable([utf8.encode('a'), utf8.encode('b')]), contentType: 'text/plain'),
      );
      expect(stream['body'], 'ab');
    });

    test('gives an empty body as an empty text', () async {
      expect(await encode(.empty), containsPair('body', ''));
    });

    test('a stream that fails gives a Fail', () async {
      final body = EncodedBody.stream(Stream<List<int>>.error(StateError('gone')), contentType: 'text/plain');
      expect(await format.encode(const {}, RawResponse(status: 200, body: body)), isA<Fail<Map<String, Object?>>>());
    });
  });

  group('LambdaRuntime.answer', () {
    test('handles the request of the event with the app and encodes the response', () async {
      final reply = await LambdaRuntime.answer(
        echoApp(),
        EventFormats.auto(),
        Invocation(requestId: 'inv_1', deadline: DateTime.utc(2030), functionArn: 'arn:test', payload: v2Event()),
      );
      final payload = ((reply as Pass<LambdaReply>).value as BufferedReply).payload! as Map<String, Object?>;
      expect(payload['statusCode'], 200);
      expect(payload['cookies'], ['a=1', 'b=2']);
      expect(jsonDecode(payload['body']! as String), {'name': 'ann', 'q': '1', 'tag': 'blue', 'session': 's1'});
    });

    test('a binary response is base64, and an unknown path is a 404 response, not an error', () async {
      Future<Map<String, Object?>> answer(String path) async {
        final invocation = Invocation(
          requestId: 'inv_1',
          deadline: DateTime.utc(2030),
          functionArn: 'arn:test',
          payload: v2Event(path: path, query: ''),
        );
        final reply = (await LambdaRuntime.answer(echoApp(), EventFormats.auto(), invocation)).valueOrNull;
        return (reply! as BufferedReply).payload! as Map<String, Object?>;
      }

      final bytes = await answer('/bytes');
      expect(bytes['isBase64Encoded'], isTrue);
      expect(base64Decode(bytes['body']! as String), [0, 1, 255]);
      expect((await answer('/nowhere'))['statusCode'], 404);
    });

    test('an event that is not an object, or that no format recognises, gives a Fail', () async {
      Future<Checked<LambdaReply>> answer(Object? payload) => LambdaRuntime.answer(
        echoApp(),
        EventFormats.auto(),
        Invocation(requestId: 'inv_1', deadline: DateTime.utc(2030), functionArn: 'arn:test', payload: payload),
      );
      expect('${((await answer('text')) as Fail).issues.single.hint}', contains('not a JSON object'));
      expect('${((await answer({'Records': <Object?>[]})) as Fail).issues.single.hint}', contains('No event format'));
    });
  });
}
