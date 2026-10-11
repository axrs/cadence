/// The change of a `RawResponse` into a relic response, and the relic handler of an app.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:cadence/cadence.dart';
import 'package:relic/relic.dart' as relic;

import 'from_relic.dart';

/// Makes a relic handler that sends each request to [app].
///
/// The handler changes the relic request with [fromRelic], calls `App.handle`, and changes the response with
/// [toRelicResponse]. The app does not throw, thus the handler does not throw.
///
/// If the request has after-response work, for example `afterCommit` effects, the handler starts it after the
/// handler returned the relic response. The work does not delay the response.
relic.Handler cadenceHandler(App<Object?, Object?> app) => (request) async {
  final handled = await app.handle(fromRelic(request));
  if (handled.afterResponse case final work?) unawaited(Future(work));
  return toRelicResponse(handled.response);
};

/// Changes [response] into a relic response.
///
/// The result has:
///
/// - The status of [response].
/// - Each value of each header, grouped by the lowercase name. A repeated header, for example `Set-Cookie`, keeps
///   all its values, in their sequence.
/// - The `Content-Type` of the body, as the type of the relic body. If the headers also have a `Content-Type`, the
///   body decides the value with `EncodedBody.contentTypeFor`.
/// - The `Content-Encoding` of the body.
/// - The bytes of the body, or its stream. If the length of a stream is known, relic sends a `Content-Length`.
///   Else relic sends the stream with chunked transfer encoding.
///
/// Relic writes the `Content-Type` and the `Content-Length` from the body, thus the headers of the result do not
/// have them. If the content type is not correct, the body has no type. This function does not read a stream body,
/// and it does not throw.
relic.Response toRelicResponse(RawResponse response) {
  final headers = <String, List<String>>{};
  for (final MapEntry(:key, :value) in response.headers.entries) {
    (headers[key.toLowerCase()] ??= []).add(value);
  }
  headers.remove('content-length');
  final body = response.body;
  final type = _bodyType(body.contentTypeFor(headers.remove('content-type')?.join(', ')));
  if (body.contentEncoding case final encoding?) headers['content-encoding'] = [encoding];
  return relic.Response(
    response.status,
    headers: relic.Headers.fromMap(headers),
    body: switch ((body.stream, body.bytes)) {
      (final stream?, _) => relic.Body(stream: stream.map(_uint8), contentLength: body.length, bodyType: type),
      (_, final bytes?) => relic.Body(bytes: _uint8(bytes), bodyType: type),
      _ => relic.Body.empty(),
    },
  );
}

/// Gives the [bytes] as a `Uint8List`. If they are one, does not copy them.
Uint8List _uint8(List<int> bytes) => bytes is Uint8List ? bytes : Uint8List.fromList(bytes);

/// Gives the relic type of the [contentType], or `null` if there is no type or the type is not correct.
relic.BodyType? _bodyType(String? contentType) {
  if (contentType == null) return null;
  try {
    final header = relic.ContentTypeHeader.parse(contentType);
    // Do not use `BodyType.fromContentType`. It adds `charset=utf-8` to a text type that has no charset.
    return relic.BodyType(
      mimeType: header.mimeType,
      encoding: header.charset == null ? null : Encoding.getByName(header.charset),
      parameters: {
        for (final MapEntry(:key, :value) in header.parameters.entries)
          if (key.toLowerCase() != 'charset') key: value,
      },
    )..validate();
  } on Object {
    return null;
  }
}
