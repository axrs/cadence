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
    final context = objectAt('requestContext', event);
    return textAt('httpMethod', event) != null && context != null && !context.containsKey('elb');
  }

  @override
  Checked<RawRequest> decode(Invocation invocation, Map<String, Object?> event) {
    final context = objectAt('requestContext', event);
    final method = textAt('httpMethod', event);
    final path = textAt('path', event);
    if (method == null || path == null) return malformedEvent('The event has no httpMethod or no path.');
    final mountPath = _mountPath(textAt('path', context), path);
    final uri = eventUri(() => _uriOf('$mountPath$path', _query(event)));
    if (uri case Fail(:final issues)) return Fail(issues);
    final body = eventBody(event['body'], base64: event['isBase64Encoded'] == true);
    if (body case Fail(:final issues)) return Fail(issues);
    return Pass(
      RawRequest(
        method: HttpMethod(method.toUpperCase()),
        uri: absoluteUri(uri.valueOrNull!, scheme: 'https', host: textAt('domainName', context)),
        headers: multiValueHeadersOf(event),
        body: body.valueOrNull!,
        pathParameters: textsOf(objectAt('pathParameters', event)),
        principal: _principal(context),
        meta: _metaOf(invocation, event, mountPath),
      ),
    );
  }

  /// Gives the stage part of the [full] path of the request context, before the [path] of the event, or `''`.
  static String _mountPath(String? full, String path) =>
      full != null && full.length > path.length && full.endsWith(path)
      ? full.substring(0, full.length - path.length)
      : '';

  /// Gives the URI of the [target] with the [query].
  ///
  /// The function writes the query text. `Uri.replace` writes an empty value as `key`, not as `key=`.
  static Uri _uriOf(String target, Map<String, List<String>> query) {
    final parsed = Uri.parse(target);
    if (query.isEmpty) return parsed;
    return parsed.replace(
      query: [
        for (final MapEntry(:key, :value) in query.entries)
          for (final item in value) '${Uri.encodeComponent(key)}=${Uri.encodeComponent(item)}',
      ].join('&'),
    );
  }

  /// Gives the meta of the request of the [event], with the [mountPath] of its stage.
  RequestMeta _metaOf(Invocation invocation, Map<String, Object?> event, String mountPath) => invocation.meta(
    source: name,
    clientIp: textAt('sourceIp', objectAt('identity', objectAt('requestContext', event))),
    raw: event,
    mountPath: mountPath,
  );

  @override
  Future<Checked<Map<String, Object?>>> encode(Map<String, Object?> event, RawResponse response) async {
    final headers = response.wireHeaders();
    final body = await encodeEventBody(headers['content-type']?.first, response);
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
    final many = objectAt('multiValueQueryStringParameters', event);
    if (many != null) {
      return {
        for (final MapEntry(:key, :value) in many.entries)
          if (value is List<Object?>) key: [for (final item in value) '${item ?? ''}'],
      };
    }
    return {
      for (final MapEntry(:key, :value) in textsOf(objectAt('queryStringParameters', event)).entries) key: [value],
    };
  }

  static Principal? _principal(Map<String, Object?>? context) {
    final authorizer = objectAt('authorizer', context);
    final claims = objectAt('claims', authorizer) ?? objectAt('claims', objectAt('jwt', authorizer));
    if (claims == null) return null;
    return Principal(subject: textAt('sub', claims), claims: Map.unmodifiable(claims));
  }
}
