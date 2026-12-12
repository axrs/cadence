import 'dart:convert';
import 'dart:io';

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_lambda/cadence_lambda.dart';
import 'package:cadence_lambda_test/cadence_lambda_test.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:test/test.dart';

/// Reads the event in `test/fixtures/lambda/[name].json`. The fixtures have the shape of the samples of the AWS
/// documentation.
Map<String, Object?> fixture(String name) =>
    jsonDecode(File('test/fixtures/lambda/$name.json').readAsStringSync()) as Map<String, Object?>;

final invocation = Invocation(requestId: 'inv_1', deadline: DateTime.utc(2030), functionArn: 'arn:test', payload: null);

RawRequest decode(Map<String, Object?> event) {
  final format = EventFormats.auto().of(event)!;
  return (format.decode(invocation, event) as Pass<RawRequest>).value;
}

/// The names of the fields of [event] and of its request context, sorted.
List<String> shapeOf(Map<String, Object?> event) => [
  ...event.keys,
  for (final key in (event['requestContext']! as Map<String, Object?>).keys) 'requestContext.$key',
]..sort();

/// A POST with a body and a header.
final _post = MkRequest.post('/products', data: {'name': 'Lamp'}).header('x-tag', 'blue');

/// The formats of HTTP events, and the function that makes an event of each.
final _formats = <(Type, Future<Map<String, Object?>> Function(MkRequest))>[
  (ApiGatewayV1Format, MkEvents.apiGatewayV1),
  (ApiGatewayV2Format, MkEvents.apiGatewayV2),
  (AlbFormat, MkEvents.alb),
];

/// The response of a payload with multi-value headers, a joined header, a cookie and a base64 body.
RawResponse _response() => responseOf(
  {
    'statusCode': 201,
    'multiValueHeaders': {
      'x-a': ['1', '2'],
    },
    'headers': {'vary': 'a, b', 'content-type': 'application/cbor'},
    'cookies': ['c=1'],
    'body': base64Encode([1, 2]),
    'isBase64Encoded': true,
  },
  listHeaders: {'vary'},
);

void main() {
  group('the golden fixtures', () {
    group('API Gateway v1', () {
      final event = fixture('apigw_v1_rest');
      final request = decode(event);

      test('is the format of the event, with its method and resource', () {
        expect(EventFormats.auto().of(event), isA<ApiGatewayV1Format>());
        expect((event['httpMethod'], event['resource']), ('GET', '/products/{productId}'));
      });

      test('gives the multi-value query and the path parameters', () {
        expect(request.uri.queryParametersAll['fields'], ['name', 'price']);
        expect(request.pathParameters, {'productId': 'p-1'});
      });

      test('gives the claims, and the path with no stage', () {
        expect(request.principal?.subject, 'user-1');
        expect((request.meta.mountPath, request.routePath), ('/prod', '/products/p-1'));
      });
    });

    group('API Gateway v2', () {
      final event = fixture('apigw_v2_http');
      final request = decode(event);

      test('is the format of the event, with its route key and source', () {
        expect(EventFormats.auto().of(event), isA<ApiGatewayV2Format>());
        expect(event['routeKey'], 'GET /products/{productId}');
        expect(request.meta.source, 'lambda:apigw-v2');
      });

      test('gives the cookies, the joined header and the query', () {
        expect(request.cookies, {'cookie1': 'a', 'cookie2': 'b'});
        expect(request.header('header1'), 'value1,value2');
        expect(request.uri.queryParametersAll['fields'], ['name', 'price']);
      });

      test('gives the claims', () {
        expect(request.principal?.claims['scope'], 'products:read');
      });
    });

    test('Function URL: the source and a base64 body', () async {
      final request = decode(fixture('function_url'));
      expect(request.meta.source, ApiGatewayV2Format.functionUrl);
      expect(request.method, HttpMethod.post);
      // The value is bytes, not decoded JSON.
      // ignore: prefer-correct-json-casts
      expect(utf8.decode((await request.body.bytes(limit: 100) as Pass).value as List<int>), '{"name":"Lamp"}');
    });

    test('ALB: the query, the cookie and no route key', () {
      final event = fixture('alb');
      expect(EventFormats.auto().of(event), isA<AlbFormat>());
      expect([event['routeKey'], event['resource']], [isNull, isNull]);
      final request = decode(event);
      expect(request.uri.query, 'query=1234ABCD');
      expect(request.cookies, {'cookie-name': 'cookie-value'});
    });
  });

  group('MkEvents', () {
    test('each event has the fields of the golden fixture of its integration', () async {
      final r = MkRequest.get('/products/p-1').query('fields', 'name');
      expect(
        shapeOf(await MkEvents.apiGatewayV1(r, claims: {'sub': 'u'})),
        containsAll(
          shapeOf(
            fixture('apigw_v1_rest'),
          ).where((key) => !key.contains('requestTimeEpoch') && !key.contains('resourceId')),
        ),
      );
      expect(
        shapeOf(await MkEvents.apiGatewayV2(r.header('cookie', 'a=1'), claims: {'sub': 'u'})),
        containsAll(
          shapeOf(fixture('apigw_v2_http')).where((key) => key != 'pathParameters' && key != 'stageVariables'),
        ),
      );
      expect(
        shapeOf(await MkEvents.alb(r, multiValueHeaders: false)),
        containsAll(shapeOf(fixture('alb'))),
      );
    });

    for (final (type, make) in _formats) {
      test('$type is recognised by its format', () async {
        expect(EventFormats.auto().of(await make(_post)).runtimeType, type);
      });

      test('$type gives back the method, the path and the headers of the request', () async {
        final request = decode(await make(_post));
        expect((request.method, request.uri.path), (HttpMethod.post, '/products'));
        expect(request.header('x-tag'), 'blue');
      });

      test('$type gives back the body of the request', () async {
        final request = decode(await make(_post));
        // The value is bytes, not decoded JSON.
        // ignore: prefer-correct-json-casts
        final bytes = (await request.body.bytes(limit: 100) as Pass).value as List<int>;
        expect(jsonDecode(utf8.decode(bytes)), {'name': 'Lamp'});
      });
    }

    test('a Function URL event has the source of a Function URL', () async {
      expect(decode(await MkEvents.functionUrl(_post)).meta.source, ApiGatewayV2Format.functionUrl);
    });

    test('the claims, the route key and the resource', () async {
      final r = MkRequest.get('/products/p-1').claims({'sub': 'user-1'});
      final v2 = await MkEvents.apiGatewayV2(r, routeKey: 'GET /products/{productId}');
      expect(v2['routeKey'], 'GET /products/{productId}');
      expect(decode(v2).principal?.subject, 'user-1');
      final v1 = await MkEvents.apiGatewayV1(r, resource: '/products/{productId}');
      expect((v1['httpMethod'], v1['resource']), ('GET', '/products/{productId}'));
      expect(decode(v1).principal?.subject, 'user-1');
    });

    for (final (type, make) in [..._formats, (ApiGatewayV2Format, MkEvents.functionUrl)]) {
      test('$type gives the client IP of the request, and an HTTPS request', () async {
        final request = decode(await make(MkRequest.get('/x').from('203.0.113.5')));
        expect((request.meta.clientIp, request.uri.scheme), ('203.0.113.5', 'https'));
      });
    }

    test('a binary body is base64, and a text body stays text', () async {
      final binary = await MkEvents.apiGatewayV2(
        MkRequest(HttpMethod.post, '/x').contentType('application/cbor').raw([0, 255]),
      );
      expect(binary['isBase64Encoded'], isTrue);
      expect(base64Decode(binary['body']! as String), [0, 255]);
      final text = await MkEvents.apiGatewayV2(MkRequest.post('/x', data: {'a': 1}));
      expect(text['isBase64Encoded'], isFalse);
      expect(text['body'], '{"a":1}');
    });
  });

  group('responseOf', () {
    test('reads multi-value headers, joined headers and cookies', () {
      final response = _response();
      expect(response.status, 201);
      expect(response.headers.values('x-a'), ['1', '2']);
      expect(response.headers.values('vary'), ['a', 'b']);
      expect(response.headers.values('set-cookie'), ['c=1']);
    });

    test('reads a base64 body with its content type', () {
      final response = _response();
      expect(response.body.contentType, 'application/cbor');
      expect(response.body.bytes, [1, 2]);
    });
  });
}
