/// The formats of the Lambda events that carry an HTTP request.
library;

import 'dart:convert';

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';

import 'alb_format.dart';
import 'api_gateway_v1_format.dart';
import 'api_gateway_v2_format.dart';
import 'invocation.dart';

/// Changes a Lambda event into a `RawRequest`, and a `RawResponse` into the response of the event.
///
/// This is not a content codec. Each format knows the JSON of one integration, for example API Gateway v2.
abstract interface class EventFormat {
  /// The name of the format. The request gives it as its source, for example `lambda:apigw-v2`.
  String get name;

  /// Whether the [event] has the shape of this format.
  bool recognises(Map<String, Object?> event);

  /// Changes the [event] of the [invocation] into a request of the core.
  ///
  /// If the event is not correct, gives a `Fail`. The runtime then sends the issues to `/invocation/{id}/error`.
  Checked<RawRequest> decode(Invocation invocation, Map<String, Object?> event);

  /// Changes the [response] into the response of the [event].
  ///
  /// Some formats need the [event] to choose the shape of the response. For example, a load balancer with
  /// multi-value headers needs `multiValueHeaders` in the response. A response with a stream body is read into
  /// memory. If the stream fails, gives a `Fail`.
  Future<Checked<Map<String, Object?>>> encode(Map<String, Object?> event, RawResponse response);
}

/// The event formats that a function accepts, in the sequence that the runtime tries them.
final class EventFormats {
  /// Makes the list of [formats].
  const EventFormats(this.formats);

  /// The formats that cadence knows:
  ///
  /// - API Gateway v2, which also covers Function URLs.
  /// - API Gateway v1.
  /// - Application Load Balancer.
  factory EventFormats.auto() => const EventFormats([ApiGatewayV2Format(), ApiGatewayV1Format(), AlbFormat()]);

  /// The formats, in the sequence that the runtime tries them.
  final List<EventFormat> formats;

  /// The first format that recognises the [event], or `null` if no format recognises it.
  EventFormat? of(Map<String, Object?> event) {
    for (final format in formats) {
      if (format.recognises(event)) return format;
    }
    return null;
  }
}

/// Gives a `Fail` with `Malformed` for an event that the format cannot read. The [reason] is the hint.
Fail<Never> malformedEvent(String reason) => Fail(Issues.single(const Malformed('event'), hint: Because(reason)));

/// Gives the URI of the request of an event, from the [parse] function.
///
/// If [parse] throws a `FormatException`, gives a `Fail` with `Malformed`.
Checked<Uri> eventUri(Uri Function() parse) {
  try {
    return Pass(parse());
  } on FormatException catch (error) {
    return malformedEvent('The path is not correct (${error.message}).');
  }
}

/// Gives the bytes of the body of an event.
///
/// If [base64] is `true`, the [body] is base64. Otherwise the body is UTF-8 text. If the body is not a text, or if
/// the base64 is not correct, gives a `Fail`.
Checked<RequestBody> eventBody(Object? body, {required bool base64}) {
  if (body == null) return Pass(RequestBody.empty());
  if (body is! String) {
    return Fail(Issues.single(const Malformed('event'), hint: const Because('The body is not a text.')));
  }
  if (!base64) return Pass(RequestBody.bytes(utf8.encode(body)));
  try {
    return Pass(RequestBody.bytes(base64Decode(body)));
  } on FormatException catch (error) {
    return Fail(
      Issues.single(const Malformed('base64'), hint: Because('The body is not correct base64 (${error.message}).')),
    );
  }
}

/// The body of a response of an event: the text, and whether the text is base64.
typedef EncodedEventBody = ({String body, bool isBase64Encoded});

/// Reads the body of the [response], and gives it as text or as base64.
///
/// A body that is text, with no content encoding, stays text. Each other body becomes base64, for example CBOR,
/// an image or a gzip body. If the stream of the body fails, gives a `Fail`.
Future<Checked<EncodedEventBody>> encodeEventBody(String? contentType, RawResponse response) async {
  final body = response.body;
  final List<int> bytes;
  if (body.stream case final stream?) {
    try {
      bytes = await stream.fold<List<int>>([], (all, chunk) => all..addAll(chunk));
    } on Object catch (error) {
      return Fail(Issues.single(const Unavailable(), hint: Because('The body of the response failed ($error).')));
    }
  } else {
    bytes = body.bytes ?? const [];
  }
  if (bytes.isEmpty) return const Pass((body: '', isBase64Encoded: false));
  if (body.contentEncoding == null && isTextType(contentType)) {
    try {
      return Pass((body: utf8.decode(bytes), isBase64Encoded: false));
    } on FormatException {
      // The bytes are not UTF-8. Send them as base64.
    }
  }
  return Pass((body: base64Encode(bytes), isBase64Encoded: true));
}

/// Whether the media type of [contentType] is text, for example `text/plain`, `application/json` or
/// `application/problem+xml`. If [contentType] is `null`, gives `false`.
bool isTextType(String? contentType) {
  if (contentType == null) return false;
  final type = contentType.split(';').first.trim().toLowerCase();
  return type.startsWith('text/') ||
      type.endsWith('+json') ||
      type.endsWith('+xml') ||
      const {
        'application/json',
        'application/xml',
        'application/javascript',
        'application/x-www-form-urlencoded',
        'application/graphql',
      }.contains(type);
}

/// Gives the text at [key] in [map], or `null` if the value is not a text.
String? textAt(String key, Map<String, Object?>? map) => switch (map?[key]) {
  final String text => text,
  _ => null,
};

/// Gives the object at [key] in [map], or `null` if the value is not an object.
Map<String, Object?>? objectAt(String key, Map<String, Object?>? map) => switch (map?[key]) {
  final Map<String, Object?> object => object,
  _ => null,
};

/// Gives the headers of an event of payload 1.0, for example of API Gateway v1 or of a load balancer.
///
/// The `multiValueHeaders` of the [event] replace the `headers` with the same name. Thus a repeated header keeps
/// each value.
Headers multiValueHeadersOf(Map<String, Object?> event) {
  final values = <String, Object>{
    for (final MapEntry(:key, :value) in textsOf(objectAt('headers', event)).entries) key.toLowerCase(): value,
  };
  if (objectAt('multiValueHeaders', event) case final many?) {
    for (final MapEntry(:key, :value) in many.entries) {
      if (value is List<Object?>) values[key.toLowerCase()] = [for (final item in value) '${item ?? ''}'];
    }
  }
  return Headers.of(values);
}

/// The form of a host: a name or an IPv6 address in brackets, and an optional port.
final _hostForm = RegExp(r'^(\[[0-9A-Fa-f:.]+\]|[A-Za-z0-9._-]+)(?::([0-9]{1,5}))?$');

/// Gives the absolute URI of a request of an event, with the [scheme] and the [host].
///
/// The [host] can have a port, for example `shop.example.com:8080`. A browser sends the port of a listener that does
/// not use the default port. The core sends `Strict-Transport-Security` only for an `https` URI with a host.
///
/// If [host] is `null`, empty or not a valid host, gives [uri]. For example, the client sends the `Host` header of a
/// load balancer, so the header can be `a@b`. This function does not throw.
Uri absoluteUri(Uri uri, {required String scheme, required String? host}) {
  final match = host == null ? null : _hostForm.firstMatch(host.trim());
  if (match == null) return uri;
  final port = switch (match[2]) {
    null => null,
    final text => int.parse(text),
  };
  if (port != null && port > 65535) return uri;
  try {
    return uri.replace(scheme: scheme, host: match[1], port: port);
  } on FormatException {
    // The host is not valid, for example an IPv6 address with a bad form.
    return uri;
  }
}

/// Gives each value of [map] that is not `null` as a text, for example the path parameters of an event.
Map<String, String> textsOf(Map<String, Object?>? map) => {
  if (map != null)
    for (final MapEntry(:key, :value) in map.entries)
      if (value != null) key: '$value',
};
