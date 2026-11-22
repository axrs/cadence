/// The event format of API Gateway HTTP APIs (payload 2.0) and of Lambda Function URLs.
library;

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';

import 'event_format.dart';
import 'invocation.dart';

/// The payload format 2.0 of API Gateway HTTP APIs. Lambda Function URLs use the same format.
///
/// - The request takes the method from `requestContext.http.method`, and the path and the query from `rawPath` and
///   `rawQueryString`.
/// - API Gateway joins the values of a repeated header with commas. The request keeps the joined value.
/// - The `cookies` of the event become one `Cookie` header.
/// - If `isBase64Encoded` is `true`, the body is base64.
/// - The `pathParameters` of the event become the path parameters of the request.
/// - The claims of a JWT authorizer become the principal of the request.
/// - If the stage is not `$default`, the path of the stage is the mount path of the request.
/// - The request is HTTPS, because API Gateway and Function URLs accept only HTTPS. The host is the
///   `domainName` of the request context.
/// - The client IP is `requestContext.http.sourceIp`. API Gateway sets it, so a client cannot change it.
///
/// The response puts each `Set-Cookie` header in `cookies`, and joins the values of each other header with commas.
/// A body that is not text is base64.
final class ApiGatewayV2Format implements EventFormat {
  /// Makes the format.
  const ApiGatewayV2Format();

  @override
  String get name => 'lambda:apigw-v2';

  /// The source of a request from a Function URL.
  static const functionUrl = 'lambda:function-url';

  @override
  bool recognises(Map<String, Object?> event) =>
      event['version'] == '2.0' && objectAt(objectAt(event, 'requestContext'), 'http') != null;

  @override
  Checked<RawRequest> decode(Map<String, Object?> event, Invocation invocation) {
    final context = objectAt(event, 'requestContext');
    final method = textAt(objectAt(context, 'http'), 'method');
    final path = textAt(event, 'rawPath');
    if (method == null || path == null) {
      return Fail(
        Issues.single(
          const Malformed('event'),
          hint: const Because('The event has no requestContext.http.method or no rawPath.'),
        ),
      );
    }
    final query = textAt(event, 'rawQueryString') ?? '';
    final Uri uri;
    try {
      uri = Uri.parse(query.isEmpty ? path : '$path?$query');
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
    final stage = textAt(context, 'stage');
    final domain = textAt(context, 'domainName') ?? '';
    return Pass(
      RawRequest(
        method: HttpMethod(method.toUpperCase()),
        uri: absoluteUri(uri, scheme: 'https', host: domain),
        headers: _headers(event),
        body: bytes,
        pathParameters: textsOf(objectAt(event, 'pathParameters')),
        principal: _principal(context),
        meta: invocation.meta(
          source: domain.contains('.lambda-url.') ? functionUrl : name,
          clientIp: textAt(objectAt(context, 'http'), 'sourceIp'),
          raw: event,
          mountPath: stage != null && stage != r'$default' && path.startsWith('/$stage') ? '/$stage' : '',
        ),
      ),
    );
  }

  @override
  Future<Checked<Map<String, Object?>>> encode(RawResponse response, Map<String, Object?> event) async {
    final headers = responseHeaders(response);
    final cookies = headers.remove('set-cookie') ?? const [];
    final body = await encodeEventBody(response, headers['content-type']?.first);
    return switch (body) {
      Pass(value: (:final body, :final isBase64Encoded)) => Pass({
        'statusCode': response.status,
        'headers': {for (final MapEntry(:key, :value) in headers.entries) key: value.join(',')},
        if (cookies.isNotEmpty) 'cookies': cookies,
        'body': body,
        'isBase64Encoded': isBase64Encoded,
      }),
      Fail(:final issues) => Fail(issues),
    };
  }

  static Headers _headers(Map<String, Object?> event) {
    final values = <String, Object>{
      for (final MapEntry(:key, :value) in textsOf(objectAt(event, 'headers')).entries) key: value,
    };
    if (event['cookies'] case final List<Object?> cookies when cookies.isNotEmpty) {
      values.removeWhere((key, _) => key.toLowerCase() == 'cookie');
      values['cookie'] = cookies.whereType<String>().join('; ');
    }
    return Headers.of(values);
  }

  static Principal? _principal(Map<String, Object?>? context) {
    final claims = objectAt(objectAt(objectAt(context, 'authorizer'), 'jwt'), 'claims');
    if (claims == null) return null;
    return Principal(subject: textAt(claims, 'sub'), claims: Map.unmodifiable(claims));
  }
}
