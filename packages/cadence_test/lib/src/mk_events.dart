/// Lambda events for tests, in the formats of API Gateway, Function URLs and load balancers.
library;

import 'dart:convert';

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_lambda/cadence_lambda.dart';
import 'package:matcher/expect.dart';

import 'mk_request.dart';

/// The Lambda integrations that [MkEvents] makes events for.
enum MkEventKind {
  /// API Gateway REST APIs, payload 1.0.
  apiGatewayV1,

  /// API Gateway HTTP APIs, payload 2.0.
  apiGatewayV2,

  /// Lambda Function URLs. The format is the format of payload 2.0.
  functionUrl,

  /// An Application Load Balancer with multi-value headers.
  alb,

  /// An Application Load Balancer without multi-value headers.
  albSingleValue,
}

/// Makes the Lambda event that an integration sends for a request, as the AWS documentation shows it.
///
/// Each method encodes the request with `MkRequest.toRaw`, then makes the event. If the request does not encode,
/// the test fails. A body that is text stays text.
/// Each other body is base64.
abstract final class MkEvents {
  /// Makes the REST API event of [request]. The [claims] are the claims of a Cognito authorizer. The default [claims] are
  /// the claims of the principal of [request]. The default [resource] is `/{proxy+}`.
  static Future<Map<String, Object?>> apiGatewayV1(
    MkRequest request, {
    Map<String, Object?>? claims,
    String? resource,
  }) => _of(.apiGatewayV1, request, claims: claims, routeKey: resource);

  /// Makes the HTTP API event of [request]. The [claims] are the claims of a JWT authorizer. The default [claims] are the
  /// claims of the principal of [request]. The default [routeKey] is `$default`.
  static Future<Map<String, Object?>> apiGatewayV2(
    MkRequest request, {
    String? routeKey,
    Map<String, Object?>? claims,
  }) => _of(.apiGatewayV2, request, claims: claims, routeKey: routeKey);

  /// Makes the Function URL event of [request].
  static Future<Map<String, Object?>> functionUrl(MkRequest request) => _of(.functionUrl, request);

  /// Makes the load balancer event of [request]. If [multiValueHeaders] is `false`, the target group has no multi-value
  /// headers.
  static Future<Map<String, Object?>> alb(MkRequest request, {bool multiValueHeaders = true}) =>
      _of(multiValueHeaders ? .alb : .albSingleValue, request);

  /// Makes the event that EventBridge Scheduler sends for the [slot] of the scheduled job [job]
  /// (`SchedulerEvent.input`, with the time in place of the context attribute).
  static Map<String, Object?> scheduler(String job, DateTime slot) => {
    ...SchedulerEvent.input(job),
    'scheduledFor': '${slot.toUtc().toIso8601String().split('.').first}Z',
  };

  /// Makes the SQS batch event with one message for each of the [jobs]. Each body is `SqsJobMessage.encode`.
  ///
  /// [receiveCount] is the `ApproximateReceiveCount` of each message, the number of the attempt.
  static Map<String, Object?> sqs(List<QueuedJob> jobs, {int receiveCount = 1}) =>
      sqsMessages([for (final job in jobs) SqsJobMessage.encode(job)], receiveCount: receiveCount);

  /// Makes the SQS batch event with one message for each of the [bodies]. The id of each message is `msg-N`, from
  /// 1.
  static Map<String, Object?> sqsMessages(List<String> bodies, {int receiveCount = 1}) => {
    'Records': [
      for (final (index, body) in bodies.indexed)
        {
          'messageId': 'msg-${index + 1}',
          'receiptHandle': 'AQEBwJnKyrHigUMZj6rYigCgxlaS3SLy0a',
          'body': body,
          'attributes': {
            'ApproximateReceiveCount': '$receiveCount',
            'SentTimestamp': '1545082649183',
            'SenderId': 'AIDAIENQZJOLO23YVJ4VO',
            'ApproximateFirstReceiveTimestamp': '1545082649185',
          },
          'messageAttributes': <String, Object?>{},
          'md5OfBody': '098f6bcd4621d373cade4e832627b4f6',
          'eventSource': 'aws:sqs',
          'eventSourceARN': 'arn:aws:sqs:us-east-1:123456789012:jobs',
          'awsRegion': 'us-east-1',
        },
    ],
  };

  static Future<Map<String, Object?>> _of(
    MkEventKind kind,
    MkRequest request, {
    Map<String, Object?>? claims,
    String? routeKey,
  }) async {
    final raw = switch (request.toRaw()) {
      Pass(:final value) => value,
      Fail(:final issues) => fail('$request does not encode: ${issues.map((issue) => issue.code).toList()}'),
    };
    return eventOf(kind, raw, claims: claims ?? request.principal?.claims, routeKey: routeKey);
  }

  /// Makes the event of the [kind] for the [request]. The conformance adapters of Lambda use it.
  ///
  /// For API Gateway v1, [routeKey] is the resource. For API Gateway v2, it is the route key.
  static Future<Map<String, Object?>> eventOf(
    MkEventKind kind,
    RawRequest request, {
    Map<String, Object?>? claims,
    String? routeKey,
  }) async {
    final bytes = [for (final chunk in await request.body.read().toList()) ...chunk];
    final body = _body(bytes, request.header('content-type'));
    final headers = <String, List<String>>{};
    for (final MapEntry(:key, :value) in request.headers.entries) {
      (headers[key.toLowerCase()] ??= []).add(value);
    }
    final _EventParts parts = (
      method: request.method.value,
      uri: request.uri,
      headers: headers,
      body: body,
      ip: request.meta.clientIp ?? MkRequest.defaultClientIp,
    );
    return switch (kind) {
      .apiGatewayV1 => _v1(parts, claims: claims, resource: routeKey ?? '/{proxy+}'),
      .apiGatewayV2 => _v2(parts, claims: claims, routeKey: routeKey ?? r'$default', domain: _apiDomain),
      .functionUrl => _v2(parts, claims: null, routeKey: r'$default', domain: _urlDomain),
      .alb => _alb(parts, headers: _forwarded(headers, parts.ip), many: true),
      .albSingleValue => _alb(parts, headers: _forwarded(headers, parts.ip), many: false),
    };
  }

  /// Gives the [headers] with the headers that a load balancer adds: `Host`, `X-Forwarded-Proto` (HTTPS) and the
  /// client at the end of `X-Forwarded-For`.
  static Map<String, List<String>> _forwarded(Map<String, List<String>> headers, String clientIp) => {
    'host': ['lambda-alb-123578498.us-east-1.elb.amazonaws.com'],
    ...headers,
    'x-forwarded-proto': ['https'],
    'x-forwarded-for': [
      ...?headers['x-forwarded-for'],
      clientIp,
    ],
  };

  static const _apiDomain = 'abcdefghij.execute-api.us-east-1.amazonaws.com';
  static const _urlDomain = 'abcdefghij.lambda-url.us-east-1.on.aws';

  static ({String? text, bool base64}) _body(List<int> bytes, String? contentType) {
    if (bytes.isEmpty) return (text: null, base64: false);
    if (isTextType(contentType)) {
      try {
        return (text: utf8.decode(bytes), base64: false);
      } on FormatException {
        // The bytes are not UTF-8. Send them as base64.
      }
    }
    return (text: base64Encode(bytes), base64: true);
  }

  static Map<String, Object?> _v1(
    _EventParts parts, {
    required Map<String, Object?>? claims,
    required String resource,
  }) {
    final path = Uri.decodeFull(parts.uri.path);
    final query = parts.uri.queryParametersAll;
    return {
      'resource': resource,
      'path': path,
      'httpMethod': parts.method,
      'headers': {for (final MapEntry(:key, :value) in parts.headers.entries) key: value.last},
      'multiValueHeaders': parts.headers,
      'queryStringParameters': query.isEmpty
          ? null
          : {for (final MapEntry(:key, :value) in query.entries) key: value.last},
      'multiValueQueryStringParameters': query.isEmpty ? null : query,
      'pathParameters': null,
      'stageVariables': null,
      'requestContext': {
        'accountId': '123456789012',
        'apiId': 'abcdefghij',
        if (claims != null) 'authorizer': {'claims': claims},
        'domainName': _apiDomain,
        'httpMethod': parts.method,
        'identity': {'sourceIp': parts.ip, 'userAgent': parts.headers['user-agent']?.last},
        'path': path,
        'protocol': 'HTTP/1.1',
        'requestId': 'c6af9ac6-7b61-11e6-9a41-93e8deadbeef',
        'resourcePath': resource,
        'stage': 'prod',
      },
      'body': parts.body.text,
      'isBase64Encoded': parts.body.base64,
    };
  }

  static Map<String, Object?> _v2(
    _EventParts parts, {
    required Map<String, Object?>? claims,
    required String routeKey,
    required String domain,
  }) {
    final cookies = [
      for (final line in parts.headers['cookie'] ?? const <String>[])
        for (final part in line.split(';'))
          if (part.trim().isNotEmpty) part.trim(),
    ];
    final query = parts.uri.queryParametersAll;
    return {
      'version': '2.0',
      'routeKey': routeKey,
      'rawPath': parts.uri.path,
      'rawQueryString': parts.uri.query,
      if (cookies.isNotEmpty) 'cookies': cookies,
      'headers': {
        for (final MapEntry(:key, :value) in parts.headers.entries)
          if (key != 'cookie') key: value.join(','),
      },
      if (query.isNotEmpty)
        'queryStringParameters': {for (final MapEntry(:key, :value) in query.entries) key: value.join(',')},
      'requestContext': {
        'accountId': '123456789012',
        'apiId': 'abcdefghij',
        if (claims != null)
          'authorizer': {
            'jwt': {'claims': claims, 'scopes': null},
          },
        'domainName': domain,
        'domainPrefix': 'abcdefghij',
        'http': {
          'method': parts.method,
          'path': parts.uri.path,
          'protocol': 'HTTP/1.1',
          'sourceIp': parts.ip,
          'userAgent': parts.headers['user-agent']?.last ?? 'agent',
        },
        'requestId': 'JKJaXmPLvHcESHA=',
        'routeKey': routeKey,
        'stage': r'$default',
        'time': '10/Mar/2020:00:03:58 +0000',
        'timeEpoch': 1583798639428,
      },
      'body': ?parts.body.text,
      'isBase64Encoded': parts.body.base64,
    };
  }

  static Map<String, Object?> _alb(
    _EventParts parts, {
    required Map<String, List<String>> headers,
    required bool many,
  }) {
    final query = <String, List<String>>{};
    for (final pair in parts.uri.query.split('&')) {
      if (pair.isEmpty) continue;
      final at = pair.indexOf('=');
      (query[at < 0 ? pair : pair.substring(0, at)] ??= []).add(at < 0 ? '' : pair.substring(at + 1));
    }
    return {
      'requestContext': {
        'elb': {
          'targetGroupArn':
              'arn:aws:elasticloadbalancing:us-east-1:123456789012:targetgroup/lambda-279XGJDqGZ5rsrHC2Fjr/49e9d65c45c6791a',
        },
      },
      'httpMethod': parts.method,
      'path': parts.uri.path,
      if (many) ...{
        'multiValueQueryStringParameters': query,
        'multiValueHeaders': headers,
      } else ...{
        'queryStringParameters': {for (final MapEntry(:key, :value) in query.entries) key: value.last},
        'headers': {for (final MapEntry(:key, :value) in headers.entries) key: value.last},
      },
      'body': parts.body.text ?? '',
      'isBase64Encoded': parts.body.base64,
    };
  }
}

/// The parts of a request that each form of event reads.
///
/// - `method`: the HTTP method.
/// - `uri`: the URI of the request.
/// - `headers`: the headers, with lowercase names.
/// - `body`: the body as text, and whether the text is base64.
/// - `ip`: the IP address of the client.
typedef _EventParts = ({
  String method,
  Uri uri,
  Map<String, List<String>> headers,
  ({String? text, bool base64}) body,
  String ip,
});
