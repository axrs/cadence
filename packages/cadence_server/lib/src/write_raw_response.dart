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
///   `RawResponse.wireHeaders` gives these headers.
/// - A `Date` header, if [response] has none.
/// - The bytes of the body with a `Content-Length`, or its stream. If the length of a stream is known, the result
///   has a `Content-Length`. Else the stream goes in chunks.
/// - For a stream, no output buffer: the server sends each chunk when the stream gives it. A slow client makes the
///   server wait, so the stream is read only as fast as the client reads it.
///
/// The function writes with `writeHttpResponse`. If [guard] is not `null`, each write of the body and the end of the
/// response have its time limit.
///
/// A `1xx`, `204` or `304` response has no body. For a `HEAD` request, `dart:io` sends the headers only. If the
/// client closes the connection, the function stops to write.
///
/// `dart:io` can refuse a header, for example a value that is not ASCII. Then the result is an empty `500`, and not
/// the status of [response] with no headers. This function does not throw.
Future<void> writeRawResponse(HttpResponse out, RawResponse response, {WriteGuard? guard}) {
  final body = response.body;
  return writeHttpResponse(
    out,
    status: response.status,
    headers: response.wireHeaders(),
    body: body.stream ?? Stream.value(body.bytes ?? const []),
    length: body.stream == null ? (body.bytes?.length ?? 0) : body.length,
    buffer: body.stream == null,
    guard: guard,
  );
}
