/// The event format of an Application Load Balancer that has a Lambda function as its target.
library;

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';

import 'event_format.dart';
import 'invocation.dart';

/// The event format of an Application Load Balancer (ALB).
///
/// - The request takes the method from `httpMethod` and the path from `path`.
/// - The load balancer does not decode the query. The request takes the query from
///   `multiValueQueryStringParameters`, or else from `queryStringParameters`, as encoded text.
/// - The `multiValueHeaders` of the event replace the `headers` with the same name.
/// - If `isBase64Encoded` is `true`, the body is base64.
/// - The load balancer sets `X-Forwarded-Proto` and adds the client to the end of `X-Forwarded-For`. The request
///   takes the scheme and the client IP from the last value of these headers, and the host from `Host`.
/// - The load balancer does no routing and no authentication. Thus the request has no path parameters, no
///   principal and no mount path.
///
/// A target group with multi-value headers sends `multiValueHeaders` in the event, and needs `multiValueHeaders`
/// in the response. Otherwise the response gives `headers`, and joins the values of each header with commas. A body
/// that is not text is base64.
///
/// If a response sets more than one cookie, enable multi-value headers on the target group. Without them, the
/// values of `Set-Cookie` are joined into one header, and a client can read them incorrectly.
final class AlbFormat implements EventFormat {
  /// Makes the format.
  const AlbFormat();

  @override
  String get name => 'lambda:alb';

  @override
  bool recognises(Map<String, Object?> event) =>
      textAt(event, 'httpMethod') != null && objectAt(objectAt(event, 'requestContext'), 'elb') != null;

  @override
  Checked<RawRequest> decode(Map<String, Object?> event, Invocation invocation) {
    final method = textAt(event, 'httpMethod');
    final path = textAt(event, 'path');
    if (method == null || path == null) {
      return Fail(
        Issues.single(const Malformed('event'), hint: const Because('The event has no httpMethod or no path.')),
      );
    }
    final query = _query(event);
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
    final headers = multiValueHeadersOf(event);
    final scheme = _last(headers.values('x-forwarded-proto'))?.toLowerCase() == 'https' ? 'https' : 'http';
    return Pass(
      RawRequest(
        method: HttpMethod(method.toUpperCase()),
        uri: absoluteUri(uri, scheme: scheme, host: headers.first('host')),
        headers: headers,
        body: bytes,
        meta: invocation.meta(source: name, clientIp: _last(headers.values('x-forwarded-for')), raw: event),
      ),
    );
  }

  @override
  Future<Checked<Map<String, Object?>>> encode(RawResponse response, Map<String, Object?> event) async {
    final headers = responseHeaders(response);
    final body = await encodeEventBody(response, headers['content-type']?.first);
    final many = event.containsKey('multiValueHeaders');
    return switch (body) {
      Pass(value: (:final body, :final isBase64Encoded)) => Pass({
        'statusCode': response.status,
        if (many)
          'multiValueHeaders': headers
        else
          'headers': {for (final MapEntry(:key, :value) in headers.entries) key: value.join(',')},
        'body': body,
        'isBase64Encoded': isBase64Encoded,
      }),
      Fail(:final issues) => Fail(issues),
    };
  }

  /// Gives the last value of a list header, or `null` if there is no value.
  ///
  /// An example is the address that the load balancer added to `X-Forwarded-For`.
  static String? _last(List<String> values) {
    final items = [
      for (final value in values)
        for (final item in value.split(','))
          if (item.trim().isNotEmpty) item.trim(),
    ];
    return items.isEmpty ? null : items.last;
  }

  /// Gives the query of the [event] as text. The keys and the values stay as the client encoded them.
  static String _query(Map<String, Object?> event) {
    final many = objectAt(event, 'multiValueQueryStringParameters');
    final pairs = many != null
        ? [
            for (final MapEntry(:key, :value) in many.entries)
              if (value is List<Object?>)
                for (final item in value) '$key=${item ?? ''}',
          ]
        : [
            for (final MapEntry(:key, :value) in textsOf(objectAt(event, 'queryStringParameters')).entries)
              '$key=$value',
          ];
    return pairs.join('&');
  }
}
