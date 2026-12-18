import 'dart:convert';

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_lambda/cadence_lambda.dart';
import 'package:test/test.dart';

import 'api_gateway_v2_format_test.dart' show echoApp, invocation;

/// An event of an Application Load Balancer, as in the AWS documentation.
///
/// If [many] is `true`, the target group has multi-value headers.
Map<String, Object?> albEvent({
  String method = 'GET',
  String path = '/echo/ann',
  Map<String, List<String>> query = const {
    'q': ['1'],
  },
  Map<String, List<String>> headers = const {
    'x-tag': ['blue'],
    'cookie': ['session=s1; theme=dark'],
  },
  bool many = false,
  Object? body,
  bool base64 = false,
}) => {
  'requestContext': {
    'elb': {'targetGroupArn': 'arn:aws:elasticloadbalancing:us-east-1:123456789012:targetgroup/lambda/1'},
  },
  'httpMethod': method,
  'path': path,
  if (many) ...{
    'multiValueQueryStringParameters': query,
    'multiValueHeaders': headers,
  } else ...{
    'queryStringParameters': {for (final MapEntry(:key, :value) in query.entries) key: value.last},
    'headers': {for (final MapEntry(:key, :value) in headers.entries) key: value.last},
  },
  'body': body ?? '',
  'isBase64Encoded': base64,
};

RawRequest decoded(Map<String, Object?> event) =>
    (const AlbFormat().decode(invocation, event) as Pass<RawRequest>).value;

void main() {
  const format = AlbFormat();

  group('recognises', () {
    test('an event of a load balancer, and not an event of API Gateway', () {
      expect(format.recognises(albEvent()), isTrue);
      expect(format.recognises(albEvent(many: true)), isTrue);
      expect(
        format.recognises({
          'httpMethod': 'GET',
          'requestContext': {'stage': 'prod'},
        }),
        isFalse,
      );
      expect(EventFormats.auto().of(albEvent()), isA<AlbFormat>());
    });
  });

  group('decode', () {
    test('takes the method, the path, the query, the headers and the cookies', () {
      final request = decoded(albEvent());
      expect((request.method, request.uri.path, request.uri.query), (HttpMethod.get, '/echo/ann', 'q=1'));
      expect(request.header('x-tag'), 'blue');
      expect(request.cookies, {'session': 's1', 'theme': 'dark'});
    });

    test('has no path parameters, no principal and no body', () async {
      final request = decoded(albEvent());
      expect(request.pathParameters, isEmpty);
      expect(request.principal, isNull);
      expect((await request.body.bytes(limit: 10) as Pass).value, isEmpty);
    });

    test('gives the mount path, the source and the request id to the meta', () {
      final meta = decoded(albEvent()).meta;
      expect((meta.mountPath, meta.source, meta.requestId), ('', 'lambda:alb', 'inv_1'));
    });

    Uri uriWith(String host) => decoded(
      albEvent(
        headers: {
          'host': [host],
        },
      ),
    ).uri;

    for (final (host, uri) in [
      ('shop.example.com', 'http://shop.example.com/echo/ann?q=1'),
      ('shop.example.com:8080', 'http://shop.example.com:8080/echo/ann?q=1'),
      ('[::1]:8443', 'http://[::1]:8443/echo/ann?q=1'),
    ]) {
      test('takes the host $host', () {
        expect(uriWith(host).toString(), uri);
      });
    }

    for (final bad in ['a@b', 'a/b', 'a:b:c', 'shop.example.com:99999', '[x']) {
      test('keeps the relative URI for the host $bad, which is not valid', () {
        expect(uriWith(bad).toString(), '/echo/ann?q=1');
      });
    }

    test('keeps the query as the client encoded it', () {
      final request = decoded(
        albEvent(
          query: {
            'q': ['a%20b'],
          },
        ),
      );
      expect(request.uri.query, 'q=a%20b');
      expect(request.uri.queryParameters['q'], 'a b');
    });

    test('with multi-value headers, keeps each value of a repeated query parameter and header', () {
      final request = decoded(
        albEvent(
          many: true,
          query: {
            'q': ['1', '2'],
          },
          headers: {
            'x-many': ['a', 'b'],
          },
        ),
      );
      expect(request.uri.queryParametersAll['q'], ['1', '2']);
      expect(request.headers.values('x-many'), ['a', 'b']);
    });

    test('decodes a base64 body', () async {
      final request = decoded(albEvent(method: 'POST', body: base64Encode([0, 1, 255]), base64: true));
      expect(request.method, HttpMethod.post);
      expect((await request.body.bytes(limit: 10) as Pass).value, [0, 1, 255]);
    });

    test('an event with a bad body or no path gives a Fail', () {
      final bad = format.decode(invocation, albEvent(body: 'not base64!', base64: true));
      expect((bad as Fail).issues.single.kind, isA<Malformed>());
      final event = albEvent()..remove('path');
      expect(format.decode(invocation, event), isA<Fail<RawRequest>>());
    });
  });

  group('encode', () {
    final response = RawResponse(
      status: 200,
      headers: Headers.of({
        'X-Many': ['1', '2'],
      }),
      body: EncodedBody.bytes(utf8.encode('{"a":1}'), contentType: 'application/json'),
    );

    test('without multi-value headers, joins the values of each header in headers', () async {
      final encoded = (await format.encode(albEvent(), response) as Pass<Map<String, Object?>>).value;
      expect(encoded, {
        'statusCode': 200,
        'headers': {'x-many': '1,2', 'content-type': 'application/json'},
        'body': '{"a":1}',
        'isBase64Encoded': false,
      });
    });

    test('without multi-value headers, gives each cookie its own header in a different case', () async {
      final cookies = [for (var index = 0; index < 5; index++) 'c$index=1; Expires=Wed, 01 Jan 2031 00:00:00 GMT'];
      final response = RawResponse(status: 204, headers: Headers.of({'Set-Cookie': cookies}));
      final encoded = (await format.encode(albEvent(), response) as Pass<Map<String, Object?>>).value;
      final headers = encoded['headers']! as Map<String, Object?>;
      expect(headers.keys, ['set-cookie', 'Set-cookie', 'sEt-cookie', 'SEt-cookie', 'seT-cookie']);
      expect(headers.values, cookies);
    });

    test('with multi-value headers, gives each header with its list of values', () async {
      final encoded = (await format.encode(albEvent(many: true), response) as Pass<Map<String, Object?>>).value;
      expect(encoded['multiValueHeaders'], {
        'x-many': ['1', '2'],
        'content-type': ['application/json'],
      });
      expect(encoded.containsKey('headers'), isFalse);
    });

    test('gives a binary body as base64', () async {
      const binary = RawResponse(
        status: 200,
        body: EncodedBody.bytes([0xa1, 0x01], contentType: 'application/cbor'),
      );
      final encoded = (await format.encode(albEvent(), binary) as Pass<Map<String, Object?>>).value;
      expect(encoded['isBase64Encoded'], isTrue);
      expect(base64Decode(encoded['body']! as String), [0xa1, 0x01]);
    });
  });

  test('LambdaRuntime.answer handles an event of a load balancer with the app', () async {
    final reply = await LambdaRuntime.answer(
      echoApp(),
      EventFormats.auto(),
      Invocation(
        requestId: 'inv_1',
        deadline: DateTime.utc(2030),
        functionArn: 'arn:test',
        payload: albEvent(many: true),
      ),
    );
    final payload = ((reply as Pass<LambdaReply>).value as BufferedReply).payload! as Map<String, Object?>;
    expect(payload['statusCode'], 200);
    expect((payload['multiValueHeaders']! as Map)['set-cookie'], ['a=1', 'b=2']);
    expect(jsonDecode(payload['body']! as String), {'name': 'ann', 'q': '1', 'tag': 'blue', 'session': 's1'});
  });
}
