/// The change of a `RawResponse` into a shelf response, and the shelf handler of an app.
library;

import 'package:cadence/cadence.dart';
import 'package:shelf/shelf.dart' as shelf;

import 'from_shelf.dart';

/// Makes a shelf handler that sends each request to [app].
///
/// The handler changes the shelf request with [fromShelf], calls the app, and changes the response with
/// [toShelfResponse]. The app does not throw, thus the handler does not throw.
shelf.Handler toShelf(App<Object?, Object?> app) =>
    (request) async => toShelfResponse(await app.call(fromShelf(request)));

/// Changes [response] into a shelf response.
///
/// The result has:
///
/// - The status of [response].
/// - Each value of each header, grouped by the lowercase name. A repeated header, for example `Set-Cookie`, keeps
///   all its values, in their sequence.
/// - The `Content-Type` and the `Content-Encoding` of the body. If the headers also have a `Content-Type`, the
///   body decides the value with `EncodedBody.contentTypeFor`.
/// - The bytes of the body, or its stream. If the length of a stream is known, the result has a `Content-Length`.
///
/// This function does not read a stream body, and it does not throw.
shelf.Response toShelfResponse(RawResponse response) {
  final headers = <String, List<String>>{};
  for (final MapEntry(:key, :value) in response.headers.entries) {
    (headers[key.toLowerCase()] ??= []).add(value);
  }
  final body = response.body;
  final type = body.contentTypeFor(headers.remove('content-type')?.join(', '));
  if (type != null) headers['content-type'] = [type];
  if (body.contentEncoding case final encoding?) headers['content-encoding'] = [encoding];
  if (body.stream != null && body.length != null) headers['content-length'] = ['${body.length}'];
  return shelf.Response(response.status, body: body.stream ?? body.bytes, headers: headers);
}
