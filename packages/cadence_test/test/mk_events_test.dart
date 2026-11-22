import 'dart:convert';
import 'dart:io';

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_lambda/cadence_lambda.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:test/test.dart';

/// Reads the event in `test/fixtures/lambda/[name].json`. The fixtures have the shape of the samples of the AWS
/// documentation.
Map<String, Object?> fixture(String name) =>
    jsonDecode(File('test/fixtures/lambda/$name.json').readAsStringSync()) as Map<String, Object?>;

final invocation = Invocation(requestId: 'inv_1', deadline: DateTime.utc(2030), functionArn: 'arn:test', payload: null);

RawRequest decode(Map<String, Object?> event) {
  final format = EventFormats.auto().of(event)!;
  return (format.decode(event, invocation) as Pass<RawRequest>).value;
}

/// The names of the fields of [event] and of its request context, sorted.
List<String> shapeOf(Map<String, Object?> event) => [
  ...event.keys,
  for (final key in (event['requestContext']! as Map<String, Object?>).keys) 'requestContext.$key',
]..sort();

void main() {
  group('the golden fixtures', () {
    test('API Gateway v1: the multi-value query, the path parameters, the claims and the stage', () {
      final event = fixture('apigw_v1_rest');
      expect(EventFormats.auto().of(event), isA<ApiGatewayV1Format>());
      expect((event['httpMethod'], event['resource']), ('GET', '/products/{productId}'));
      final request = decode(event);
      expect(request.uri.queryParametersAll['fields'], ['name', 'price']);
      expect(request.pathParameters, {'productId': 'p-1'});
      expect(request.principal?.subject, 'user-1');
      expect(request.meta.mountPath, '/prod');
      expect(request.routePath, '/products/p-1');
    });

    test('API Gateway v2: the cookies, the joined header, the claims and the route key', () {
      final event = fixture('apigw_v2_http');
      expect(EventFormats.auto().of(event), isA<ApiGatewayV2Format>());
      expect(event['routeKey'], 'GET /products/{productId}');
      final request = decode(event);
      expect(request.cookies, {'cookie1': 'a', 'cookie2': 'b'});
      expect(request.header('header1'), 'value1,value2');
      expect(request.uri.queryParametersAll['fields'], ['name', 'price']);
      expect(request.principal?.claims['scope'], 'products:read');
      expect(request.meta.source, 'lambda:apigw-v2');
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

    test('each event is recognised by its format, and gives back the request', () async {
      final r = MkRequest.post('/products', data: {'name': 'Lamp'}).header('x-tag', 'blue');
      final events = {
        ApiGatewayV1Format: await MkEvents.apiGatewayV1(r),
        ApiGatewayV2Format: await MkEvents.apiGatewayV2(r),
        AlbFormat: await MkEvents.alb(r),
      };
      for (final MapEntry(key: type, value: event) in events.entries) {
        expect(EventFormats.auto().of(event).runtimeType, type);
        final request = decode(event);
        expect(request.method, HttpMethod.post, reason: '$type');
        expect(request.uri.path, '/products', reason: '$type');
        expect(request.header('x-tag'), 'blue', reason: '$type');
        // The value is bytes, not decoded JSON.
        // ignore: prefer-correct-json-casts
        expect(jsonDecode(utf8.decode((await request.body.bytes(limit: 100) as Pass).value as List<int>)), {
          'name': 'Lamp',
        });
      }
      expect(decode(await MkEvents.functionUrl(r)).meta.source, ApiGatewayV2Format.functionUrl);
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

    test('each event gives the client IP of the request, and an HTTPS request', () async {
      final r = MkRequest.get('/x').from('203.0.113.5');
      for (final event in [
        await MkEvents.apiGatewayV1(r),
        await MkEvents.apiGatewayV2(r),
        await MkEvents.functionUrl(r),
        await MkEvents.alb(r),
      ]) {
        final request = decode(event);
        expect(request.meta.clientIp, '203.0.113.5');
        expect(request.uri.scheme, 'https');
      }
    });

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
    test('reads multi-value headers, joined headers, cookies and a base64 body', () async {
      final response = responseOf(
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
      expect(response.status, 201);
      expect(response.headers.values('x-a'), ['1', '2']);
      expect(response.headers.values('vary'), ['a', 'b']);
      expect(response.headers.values('set-cookie'), ['c=1']);
      expect(response.body.contentType, 'application/cbor');
      expect(response.body.bytes, [1, 2]);
    });
  });
}
