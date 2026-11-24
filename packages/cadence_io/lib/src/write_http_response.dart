/// The write of a response to a `dart:io` response, for each server adapter on `dart:io`.
library;

import 'dart:io';

import 'package:cadence/cadence.dart' show reasonPhraseOf;

import 'write_guard.dart';

/// The headers that [writeHttpResponse] sets itself from the length of the body.
const _framing = {HttpHeaders.contentLengthHeader, HttpHeaders.transferEncodingHeader};

/// Writes a response with [status], [headers] and [body] to the `dart:io` response [out], and closes [out].
///
/// The result has:
///
/// - The status and its reason phrase.
/// - Each value of each header in [headers]. A repeated header, for example `Set-Cookie`, keeps all its values,
///   each on its own line. `dart:io` does not join them with a comma. A response with no `Content-Type` in
///   [headers] has no `Content-Type`.
/// - A `Date` header, if [headers] has none.
/// - A `Content-Length` of [length], or, if [length] is `null`, the body in chunks. The function ignores the
///   `Content-Length` and the `Transfer-Encoding` of [headers].
/// - The bytes of [body]. If [buffer] is `false`, the server sends each chunk when [body] gives it.
///
/// A `1xx`, `204` or `304` response has no body. For a `HEAD` request, `dart:io` sends the headers only.
///
/// If [guard] is not `null`, each write of the body and the end of the response have its time limit. If the client
/// closes the connection, the function stops to write.
///
/// `dart:io` can refuse a header, for example a value with CR or LF. Then the result is an empty `500` with a
/// `Date`, and not the status with some of its headers. This function does not throw.
Future<void> writeHttpResponse(
  HttpResponse out, {
  required int status,
  required Map<String, List<String>> headers,
  required Stream<List<int>> body,
  int? length,
  bool buffer = true,
  WriteGuard? guard,
}) async {
  try {
    if (!_writeHead(out, status, headers)) return await _writeError(out);
    final hasBody = status >= 200 && status != 204 && status != 304;
    if (hasBody) _writeFraming(out, length);
    out.bufferOutput = buffer;
    final sent = hasBody ? body : const Stream<List<int>>.empty();
    await out.addStream(guard == null ? sent : guard.stream(sent));
  } on Object {
    // The client closed the connection, or the stream of the body failed. Nothing more can go to the client.
  }
  await _close(out, guard);
}

/// Writes the status and the [headers] to [out]. Gives `false` if `dart:io` refuses a header.
bool _writeHead(HttpResponse out, int status, Map<String, List<String>> headers) {
  out.statusCode = status;
  if (reasonPhraseOf(status) case final phrase?) out.reasonPhrase = phrase;
  out
    ..headers.chunkedTransferEncoding = false
    ..headers.removeAll(HttpHeaders.contentTypeHeader);
  try {
    for (final MapEntry(key: name, value: values) in headers.entries) {
      if (_framing.contains(name.toLowerCase())) continue;
      if (values.length > 1) out.headers.noFolding(name);
      out.headers.set(name, values);
    }
  } on FormatException {
    return false;
  }
  if (!headers.keys.any((name) => name.toLowerCase() == HttpHeaders.dateHeader)) {
    out.headers.date = DateTime.now().toUtc();
  }
  return true;
}

/// Sets the `Content-Length` of [out] to [length], or sends the body in chunks if [length] is `null`.
void _writeFraming(HttpResponse out, int? length) {
  if (length == null) {
    out.headers.chunkedTransferEncoding = true;
    return;
  }
  out.contentLength = length;
}

/// Writes an empty `500` with a `Date` to [out], in place of a response with a header that `dart:io` refused.
///
/// Do not send the status of the response with some of its headers. The client then keeps a body that is not
/// complete, and sees no error.
Future<void> _writeError(HttpResponse out) async {
  out
    ..statusCode = HttpStatus.internalServerError
    ..reasonPhrase = reasonPhraseOf(HttpStatus.internalServerError) ?? 'Internal Server Error'
    ..headers.clear()
    ..headers.date = DateTime.now().toUtc()
    ..contentLength = 0;
  await out.close();
}

/// Closes [out]. The last bytes can wait for the client after the body ends, so the close has the limit of [guard].
Future<void> _close(HttpResponse out, WriteGuard? guard) async {
  try {
    await (guard == null ? out.close() : out.close().timeout(guard.limit, onTimeout: guard.stall));
  } on Object {
    // The connection is already closed.
  }
}
