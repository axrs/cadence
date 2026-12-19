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
/// - The claims of a JWT authorizer, or the context of a Lambda authorizer, become the principal of the request.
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
      event['version'] == '2.0' && objectAt('http', objectAt('requestContext', event)) != null;

  @override
  Checked<RawRequest> decode(Invocation invocation, Map<String, Object?> event) {
    final context = objectAt('requestContext', event);
    final method = textAt('method', objectAt('http', context));
    final path = textAt('rawPath', event);
    if (method == null || path == null) return malformedEvent(_noMethod);
    final query = textAt('rawQueryString', event) ?? '';
    final uri = eventUri(() => Uri.parse(query.isEmpty ? path : '$path?$query'));
    if (uri case Fail(:final issues)) return Fail(issues);
    final body = eventBody(event['body'], base64: event['isBase64Encoded'] == true);
    if (body case Fail(:final issues)) return Fail(issues);
    return Pass(
      RawRequest(
        method: HttpMethod(method.toUpperCase()),
        uri: absoluteUri(uri.valueOrNull!, scheme: 'https', host: textAt('domainName', context) ?? ''),
        headers: _headers(event),
        body: body.valueOrNull!,
        pathParameters: textsOf(objectAt('pathParameters', event)),
        principal: _principal(context),
        meta: _metaOf(invocation, event, path),
      ),
    );
  }

  /// The hint of an event with no method or no path.
  static const _noMethod = 'The event has no requestContext.http.method or no rawPath.';

  /// Gives the meta of the request of the [event] with the [path].
  ///
  /// A Function URL has a domain with `.lambda-url.`. A stage that is not `$default` is the mount path.
  RequestMeta _metaOf(Invocation invocation, Map<String, Object?> event, String path) {
    final context = objectAt('requestContext', event);
    final stage = textAt('stage', context);
    final domain = textAt('domainName', context) ?? '';
    return invocation.meta(
      source: domain.contains('.lambda-url.') ? functionUrl : name,
      clientIp: textAt('sourceIp', objectAt('http', context)),
      raw: event,
      mountPath: stage != null && stage != r'$default' && path.startsWith('/$stage') ? '/$stage' : '',
    );
  }

  @override
  Future<Checked<Map<String, Object?>>> encode(Map<String, Object?> event, RawResponse response) async {
    final headers = response.wireHeaders();
    final cookies = headers.remove('set-cookie') ?? const [];
    final body = await encodeEventBody(headers['content-type']?.first, response);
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
      for (final MapEntry(:key, :value) in textsOf(objectAt('headers', event)).entries) key: value,
    };
    if (event['cookies'] case final List<Object?> cookies when cookies.isNotEmpty) {
      values.removeWhere((key, _) => key.toLowerCase() == 'cookie');
      values['cookie'] = cookies.whereType<String>().join('; ');
    }
    return Headers.of(values);
  }

  static Principal? _principal(Map<String, Object?>? context) {
    final authorizer = objectAt('authorizer', context);
    final claims = objectAt('claims', objectAt('jwt', authorizer)) ?? objectAt('lambda', authorizer);
    if (claims == null) return null;
    return Principal(subject: textAt('sub', claims), claims: Map.unmodifiable(claims));
  }
}
