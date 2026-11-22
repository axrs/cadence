/// The change of a `RawResponse` into a `dart:io` response.
library;

import 'dart:io';

import 'package:cadence/cadence.dart';
import 'package:cadence_io/cadence_io.dart';

/// Writes [response] to the `dart:io` response [out], and closes [out].
///
/// The result has:
///
/// - The status of [response].
/// - Each value of each header, grouped by the lowercase name. A repeated header, for example `Set-Cookie`, keeps
///   all its values, each on its own line. `dart:io` does not join them with a comma.
/// - The `Content-Type` and the `Content-Encoding` of the body. If the headers also have a `Content-Type`, the
///   body decides the value with `EncodedBody.contentTypeFor`. A response with no type has no `Content-Type`.
/// - A `Date` header, if [response] has none.
/// - The bytes of the body with a `Content-Length`, or its stream. If the length of a stream is known, the result
///   has a `Content-Length`. Else the stream goes in chunks.
/// - For a stream, no output buffer: the server sends each chunk when the stream gives it. A slow client makes the
///   server wait, so the stream is read only as fast as the client reads it.
///
/// If [guard] is not `null`, each write of the body and the end of the response have its time limit.
///
/// A `1xx`, `204` or `304` response has no body. For a `HEAD` request, `dart:io` sends the headers only. If the
/// client closes the connection, the function stops to write.
///
/// `dart:io` can refuse a header, for example a value that is not ASCII. Then the result is an empty `500`, and not
/// the status of [response] with no headers. This function does not throw.
Future<void> writeRawResponse(RawResponse response, HttpResponse out, {WriteGuard? guard}) async {
  final headers = <String, List<String>>{};
  for (final MapEntry(:key, :value) in response.headers.entries) {
    (headers[key.toLowerCase()] ??= []).add(value);
  }
  for (final name in [HttpHeaders.contentLengthHeader, HttpHeaders.transferEncodingHeader]) {
    headers.remove(name);
  }
  final body = response.body;
  final type = body.contentTypeFor(headers.remove(HttpHeaders.contentTypeHeader)?.join(', '));
  if (type != null) headers[HttpHeaders.contentTypeHeader] = [type];
  if (body.contentEncoding case final encoding?) headers[HttpHeaders.contentEncodingHeader] = [encoding];
  final status = response.status;
  final hasBody = status >= 200 && status != 204 && status != 304;
  try {
    out.statusCode = status;
    if (reasonPhraseOf(status) case final phrase?) out.reasonPhrase = phrase;
    out
      ..headers.chunkedTransferEncoding = false
      ..headers.removeAll(HttpHeaders.contentTypeHeader);
    try {
      for (final MapEntry(key: name, value: values) in headers.entries) {
        if (values.length > 1) out.headers.noFolding(name);
        out.headers.set(name, values);
      }
    } on FormatException {
      // Do not send the status of the response with some of its headers. The client then keeps a body that is not
      // complete, and sees no error. Send an empty `500` in its place.
      out
        ..statusCode = HttpStatus.internalServerError
        ..reasonPhrase = reasonPhraseOf(HttpStatus.internalServerError) ?? 'Internal Server Error'
        ..headers.clear()
        ..headers.date = DateTime.now().toUtc()
        ..contentLength = 0;
      await out.close();
      return;
    }
    if (!headers.containsKey(HttpHeaders.dateHeader)) out.headers.date = DateTime.now().toUtc();
    switch ((body.stream, body.bytes)) {
      case (final stream?, _):
        out.bufferOutput = false;
        if (body.length case final length? when hasBody) {
          out.contentLength = length;
        } else if (hasBody) {
          out.headers.chunkedTransferEncoding = true;
        }
        final sent = hasBody ? stream : const Stream<List<int>>.empty();
        await out.addStream(guard == null ? sent : guard.stream(sent));
      case (_, final bytes?) when hasBody:
        out.contentLength = bytes.length;
        if (guard == null) {
          out.add(bytes);
        } else {
          await out.addStream(guard.stream(Stream.value(bytes)));
        }
      case _ when hasBody:
        out.contentLength = 0;
      case _:
        break;
    }
  } on Object {
    // The client closed the connection, or the stream of the body failed. Nothing more can go to the client.
  }
  try {
    // The last bytes can wait for the client after the body ends.
    await (guard == null ? out.close() : out.close().timeout(guard.limit, onTimeout: guard.stall));
  } on Object {
    // The connection is already closed.
  }
}
