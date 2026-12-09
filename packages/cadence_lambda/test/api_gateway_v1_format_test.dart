import 'dart:convert';

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_lambda/cadence_lambda.dart';
import 'package:test/test.dart';

import 'api_gateway_v2_format_test.dart' show echoApp, invocation;

/// A REST API event of payload 1.0, as in the AWS documentation.
Map<String, Object?> v1Event({
  String method = 'GET',
  String path = '/echo/ann',
  String? contextPath,
  Map<String, Object?>? query = const {'q': '1'},
  Map<String, Object?>? multiQuery = const {
    'q': ['1'],
  },
  Map<String, Object?> headers = const {'X-Tag': 'blue', 'Cookie': 'session=s1; theme=dark'},
  Map<String, Object?>? multiHeaders = const {
    'X-Tag': ['blue'],
    'Cookie': ['session=s1; theme=dark'],
  },
  Object? body,
  bool base64 = false,
  Map<String, Object?>? pathParameters,
  Map<String, Object?>? authorizer,
}) => {
  'resource': '/echo/{name}',
  'path': path,
  'httpMethod': method,
  'headers': headers,
  'multiValueHeaders': ?multiHeaders,
  'queryStringParameters': query,
  'multiValueQueryStringParameters': multiQuery,
  'pathParameters': pathParameters,
  'stageVariables': null,
  'requestContext': {
    'accountId': '123456789012',
    'apiId': 'api-id',
    'authorizer': ?authorizer,
    'domainName': 'id.execute-api.us-east-1.amazonaws.com',
    'httpMethod': method,
    'identity': {'sourceIp': '192.0.2.1', 'userAgent': 'agent'},
    'path': contextPath ?? '/prod$path',
    'protocol': 'HTTP/1.1',
    'requestId': 'id',
    'resourcePath': '/echo/{name}',
    'stage': 'prod',
  },
  'body': body,
  'isBase64Encoded': base64,
};

RawRequest decoded(Map<String, Object?> event) =>
    (const ApiGatewayV1Format().decode(invocation, event) as Pass<RawRequest>).value;

void main() {
  const format = ApiGatewayV1Format();

  group('recognises', () {
    test('an event of payload 1.0, and not an event of v2 or of a load balancer', () {
      expect(format.recognises(v1Event()), isTrue);
      expect(format.recognises({'version': '2.0', 'rawPath': '/'}), isFalse);
      expect(
        format.recognises({
          'httpMethod': 'GET',
          'requestContext': {
            'elb': {'targetGroupArn': 'arn'},
          },
        }),
        isFalse,
      );
      expect(EventFormats.auto().of(v1Event()), isA<ApiGatewayV1Format>());
    });
  });

  group('decode', () {
    test('takes the method, the path, the query, the headers and the cookies', () {
      final request = decoded(v1Event());
      expect((request.method, request.uri.path), (HttpMethod.get, '/prod/echo/ann'));
      expect(request.uri.queryParametersAll, {
        'q': ['1'],
      });
      expect(request.header('x-tag'), 'blue');
      expect(request.cookies, {'session': 's1', 'theme': 'dark'});
    });

    test('has no body', () async {
      expect((await decoded(v1Event()).body.bytes(limit: 10) as Pass).value, isEmpty);
    });

    test('the prefix of requestContext.path is the mount path', () {
      final staged = decoded(v1Event());
      expect(staged.meta.mountPath, '/prod');
      expect(staged.routePath, '/echo/ann');
      final custom = decoded(v1Event(contextPath: '/echo/ann'));
      expect(custom.meta.mountPath, '');
      expect(custom.uri.path, '/echo/ann');
    });

    test('keeps each value of a repeated query parameter and of a repeated header', () {
      final request = decoded(
        v1Event(
          multiQuery: {
            'q': ['1', '2'],
          },
          multiHeaders: {
            'X-Many': ['a', 'b'],
          },
        ),
      );
      expect(request.uri.queryParametersAll['q'], ['1', '2']);
      expect(request.headers.values('x-many'), ['a', 'b']);
      expect(request.header('x-tag'), 'blue');
    });

    test('without the multi-value fields, uses the single values', () {
      final request = decoded(v1Event(multiQuery: null, multiHeaders: null));
      expect(request.uri.queryParametersAll['q'], ['1']);
      expect(request.header('x-tag'), 'blue');
      expect(decoded(v1Event(query: null, multiQuery: null)).uri.hasQuery, isFalse);
      final empty = decoded(
        v1Event(
          multiQuery: {
            'empty': [''],
            'q': ['a b'],
          },
        ),
      );
      expect(empty.uri.query, 'empty=&q=a%20b');
    });

    test('gives the source and the invocation to the meta', () {
      final meta = decoded(v1Event()).meta;
      expect(meta.source, 'lambda:apigw-v1');
      expect(meta.requestId, 'inv_1');
      expect(meta.traceId, invocation.traceId);
    });

    test('decodes a base64 body and a text body', () async {
      final binary = decoded(v1Event(body: base64Encode([0, 1, 255]), base64: true));
      expect((await binary.body.bytes(limit: 10) as Pass).value, [0, 1, 255]);
      final text = decoded(v1Event(body: 'héllo'));
      // The value is bytes, not decoded JSON.
      // ignore: prefer-correct-json-casts
      expect(utf8.decode((await text.body.bytes(limit: 10) as Pass).value as List<int>), 'héllo');
    });

    test('takes the path parameters', () {
      expect(decoded(v1Event(pathParameters: {'name': 'ann'})).pathParameters, {'name': 'ann'});
    });

    for (final (name, authorizer, subject) in [
      (
        'a Cognito authorizer',
        {
          'claims': {'sub': 'user-1', 'email': 'a@example.com'},
        },
        'user-1',
      ),
      (
        'a JWT authorizer',
        {
          'jwt': {
            'claims': {'sub': 'user-2'},
          },
        },
        'user-2',
      ),
    ]) {
      test('takes the claims of $name', () {
        expect(decoded(v1Event(authorizer: authorizer)).principal?.subject, subject);
      });
    }

    test('with no authorizer, has no principal', () {
      expect(decoded(v1Event()).principal, isNull);
    });

    test('an event with a bad body or no path gives a Fail', () {
      final bad = format.decode(invocation, v1Event(body: 'not base64!', base64: true));
      expect((bad as Fail).issues.single.kind, isA<Malformed>());
      final event = v1Event()..remove('path');
      expect(format.decode(invocation, event), isA<Fail<RawRequest>>());
    });
  });

  group('encode', () {
    test('gives each header with its list of values, and keeps a JSON body as text', () async {
      final response = RawResponse(
        status: 201,
        headers: Headers.of({
          'Set-Cookie': ['a=1', 'b=2'],
        }),
        body: EncodedBody.bytes(utf8.encode('{"a":1}'), contentType: 'application/json'),
      );
      final encoded = (await format.encode(const {}, response) as Pass<Map<String, Object?>>).value;
      expect(encoded, {
        'statusCode': 201,
        'multiValueHeaders': {
          'set-cookie': ['a=1', 'b=2'],
          'content-type': ['application/json'],
        },
        'body': '{"a":1}',
        'isBase64Encoded': false,
      });
    });

    test('gives a binary body as base64', () async {
      const response = RawResponse(
        status: 200,
        body: EncodedBody.bytes([0xa1, 0x01], contentType: 'application/cbor'),
      );
      final encoded = (await format.encode(const {}, response) as Pass<Map<String, Object?>>).value;
      expect(encoded['isBase64Encoded'], isTrue);
      expect(base64Decode(encoded['body']! as String), [0xa1, 0x01]);
    });
  });

  test('LambdaRuntime.answer handles a REST API event with the app', () async {
    final reply = await LambdaRuntime.answer(
      echoApp(),
      EventFormats.auto(),
      Invocation(requestId: 'inv_1', deadline: DateTime.utc(2030), functionArn: 'arn:test', payload: v1Event()),
    );
    final payload = ((reply as Pass<LambdaReply>).value as BufferedReply).payload! as Map<String, Object?>;
    expect(payload['statusCode'], 200);
    expect((payload['multiValueHeaders']! as Map)['set-cookie'], ['a=1', 'b=2']);
    expect(jsonDecode(payload['body']! as String), {'name': 'ann', 'q': '1', 'tag': 'blue', 'session': 's1'});
  });
}
