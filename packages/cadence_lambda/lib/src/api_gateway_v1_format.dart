/// The event format of API Gateway REST APIs, and of HTTP APIs with the payload 1.0.
library;

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';

import 'event_format.dart';
import 'invocation.dart';

/// The payload format 1.0 of API Gateway. REST APIs use this format, and HTTP APIs can use it.
///
/// - The request takes the method from `httpMethod`.
/// - The request takes the query from `multiValueQueryStringParameters`, or else from `queryStringParameters`.
/// - The `multiValueHeaders` of the event replace the `headers` with the same name. Thus a repeated header keeps
///   each value.
/// - If `isBase64Encoded` is `true`, the body is base64.
/// - The `pathParameters` of the event become the path parameters of the request.
/// - The claims of a Cognito authorizer (`authorizer.claims`) or of a JWT authorizer (`authorizer.jwt.claims`)
///   become the principal of the request.
/// - If `requestContext.path` has a prefix before the `path` of the event, for example the stage, the prefix is the
///   mount path of the request.
/// - The request is HTTPS, because API Gateway accepts only HTTPS. The host is the `domainName` of the request
///   context.
/// - The client IP is `requestContext.identity.sourceIp`. API Gateway sets it, so a client cannot change it.
///
/// The response gives each header in `multiValueHeaders`, with a list of values. A body that is not text is base64.
/// A REST API must list the binary media types in `binaryMediaTypes`, for example `application/cbor`.
final class ApiGatewayV1Format implements EventFormat {
  /// Makes the format.
  const ApiGatewayV1Format();

  @override
  String get name => 'lambda:apigw-v1';

  @override
  bool recognises(Map<String, Object?> event) {
    final context = objectAt(event, 'requestContext');
    return textAt(event, 'httpMethod') != null && context != null && !context.containsKey('elb');
  }

  @override
  Checked<RawRequest> decode(Map<String, Object?> event, Invocation invocation) {
    final context = objectAt(event, 'requestContext');
    final method = textAt(event, 'httpMethod');
    final path = textAt(event, 'path');
    if (method == null || path == null) {
      return Fail(
        Issues.single(const Malformed('event'), hint: const Because('The event has no httpMethod or no path.')),
      );
    }
    final full = textAt(context, 'path');
    final mountPath = full != null && full.length > path.length && full.endsWith(path)
        ? full.substring(0, full.length - path.length)
        : '';
    final Uri uri;
    try {
      final parsed = Uri.parse('$mountPath$path');
      final query = _query(event);
      // Write the query text here. `Uri.replace` writes an empty value as `key`, not as `key=`.
      uri = query.isEmpty
          ? parsed
          : parsed.replace(
              query: [
                for (final MapEntry(:key, :value) in query.entries)
                  for (final item in value) '${Uri.encodeComponent(key)}=${Uri.encodeComponent(item)}',
              ].join('&'),
            );
    } on FormatException catch (error) {
      return Fail(
        Issues.single(const Malformed('event'), hint: Because('The path is not correct (${error.message}).')),
      );
    }
    final body = eventBody(event['body'], base64: event['isBase64Encoded'] == true);
    final RequestBody bytes;
    switch (body) {
      case Pass(:final value):
        bytes = value;
      case Fail(:final issues):
        return Fail(issues);
    }
    final headers = multiValueHeadersOf(event);
    return Pass(
      RawRequest(
        method: HttpMethod(method.toUpperCase()),
        uri: absoluteUri(uri, scheme: 'https', host: textAt(context, 'domainName')),
        headers: headers,
        body: bytes,
        pathParameters: textsOf(objectAt(event, 'pathParameters')),
        principal: _principal(context),
        meta: invocation.meta(
          source: name,
          clientIp: textAt(objectAt(context, 'identity'), 'sourceIp'),
          raw: event,
          mountPath: mountPath,
        ),
      ),
    );
  }

  @override
  Future<Checked<Map<String, Object?>>> encode(RawResponse response, Map<String, Object?> event) async {
    final headers = responseHeaders(response);
    final body = await encodeEventBody(response, headers['content-type']?.first);
    return switch (body) {
      Pass(value: (:final body, :final isBase64Encoded)) => Pass({
        'statusCode': response.status,
        'multiValueHeaders': headers,
        'body': body,
        'isBase64Encoded': isBase64Encoded,
      }),
      Fail(:final issues) => Fail(issues),
    };
  }

  static Map<String, List<String>> _query(Map<String, Object?> event) {
    final many = objectAt(event, 'multiValueQueryStringParameters');
    if (many != null) {
      return {
        for (final MapEntry(:key, :value) in many.entries)
          if (value is List<Object?>) key: [for (final item in value) '${item ?? ''}'],
      };
    }
    return {
      for (final MapEntry(:key, :value) in textsOf(objectAt(event, 'queryStringParameters')).entries) key: [value],
    };
  }

  static Principal? _principal(Map<String, Object?>? context) {
    final authorizer = objectAt(context, 'authorizer');
    final claims = objectAt(authorizer, 'claims') ?? objectAt(objectAt(authorizer, 'jwt'), 'claims');
    if (claims == null) return null;
    return Principal(subject: textAt(claims, 'sub'), claims: Map.unmodifiable(claims));
  }
}
