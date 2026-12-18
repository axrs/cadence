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
/// A browser cannot read two cookies in one `Set-Cookie` header. Thus without multi-value headers, the format gives
/// each cookie its own key, with the letters in a different case: `set-cookie`, `Set-cookie`, `sEt-cookie`. A client
/// reads the name of a header in each case. If you can, enable multi-value headers on the target group.
final class AlbFormat implements EventFormat {
  /// Makes the format.
  const AlbFormat();

  @override
  String get name => 'lambda:alb';

  @override
  bool recognises(Map<String, Object?> event) =>
      textAt('httpMethod', event) != null && objectAt('elb', objectAt('requestContext', event)) != null;

  @override
  Checked<RawRequest> decode(Invocation invocation, Map<String, Object?> event) {
    final method = textAt('httpMethod', event);
    final path = textAt('path', event);
    if (method == null || path == null) return malformedEvent('The event has no httpMethod or no path.');
    final query = _query(event);
    final uri = eventUri(() => Uri.parse(query.isEmpty ? path : '$path?$query'));
    if (uri case Fail(:final issues)) return Fail(issues);
    final body = eventBody(event['body'], base64: event['isBase64Encoded'] == true);
    if (body case Fail(:final issues)) return Fail(issues);
    final headers = multiValueHeadersOf(event);
    final scheme = _last(headers.values('x-forwarded-proto'))?.toLowerCase() == 'https' ? 'https' : 'http';
    return Pass(
      RawRequest(
        method: HttpMethod(method.toUpperCase()),
        uri: absoluteUri(uri.valueOrNull!, scheme: scheme, host: headers.first('host')),
        headers: headers,
        body: body.valueOrNull!,
        meta: invocation.meta(source: name, clientIp: _last(headers.values('x-forwarded-for')), raw: event),
      ),
    );
  }

  @override
  Future<Checked<Map<String, Object?>>> encode(Map<String, Object?> event, RawResponse response) async {
    final headers = response.wireHeaders();
    final body = await encodeEventBody(headers['content-type']?.first, response);
    final many = event.containsKey('multiValueHeaders');
    return switch (body) {
      Pass(value: (:final body, :final isBase64Encoded)) => Pass({
        'statusCode': response.status,
        if (many)
          'multiValueHeaders': headers
        else
          'headers': {
            for (final MapEntry(:key, :value) in headers.entries)
              if (key == 'set-cookie') ..._cookieHeaders(value) else key: value.join(','),
          },
        'body': body,
        'isBase64Encoded': isBase64Encoded,
      }),
      Fail(:final issues) => Fail(issues),
    };
  }

  /// Gives one header for each of the [cookies]. Each key is `set-cookie` with the letters in a different case.
  static Map<String, String> _cookieHeaders(List<String> cookies) => {
    for (final (index, cookie) in cookies.indexed) _cased('set-cookie', index): cookie,
  };

  /// Gives the [name] with an upper case letter for each bit of [bits] that is 1. The first letter is the lowest bit.
  static String _cased(String name, int bits) {
    var rest = bits;
    final text = StringBuffer();
    for (final char in name.split('')) {
      final isLetter = char != '-';
      text.write(isLetter && rest.isOdd ? char.toUpperCase() : char);
      if (isLetter) rest >>= 1;
    }
    return text.toString();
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
    final many = objectAt('multiValueQueryStringParameters', event);
    final pairs = many != null
        ? [
            for (final MapEntry(:key, :value) in many.entries)
              if (value is List<Object?>)
                for (final item in value) '$key=${item ?? ''}',
          ]
        : [
            for (final MapEntry(:key, :value) in textsOf(objectAt('queryStringParameters', event)).entries)
              '$key=$value',
          ];
    return pairs.join('&');
  }
}
