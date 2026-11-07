/// The change of a `RawResponse` into a shelf response, and the shelf handler of an app.
library;

import 'package:cadence/cadence.dart';
import 'package:cadence_io/cadence_io.dart';
import 'package:shelf/shelf.dart' as shelf;

import 'client_ip.dart';
import 'from_shelf.dart';

/// Makes a shelf handler that sends each request to [app].
///
/// The handler changes the shelf request with [fromShelf], calls `App.handle`, and changes the response with
/// [toShelfResponse]. The app does not throw, thus the handler does not throw.
///
/// If the request has after-response work, for example `afterCommit` effects, the handler gives it to
/// [afterResponse]. The work starts after the handler returned the shelf response. Give your own queue to wait for
/// the work when the server stops. The default is a new queue for this handler.
///
/// The handler reads the body of the request to the end before it returns the response, with `GuardedBody`. Thus the
/// client sees a `413`, also if the engine stops to read a chunked body at the limit.
///
/// The [clientIp] strategy decides `RequestMeta.clientIp`. The default trusts no header.
///
/// If `Host`, `X-Forwarded-Host` or `X-Forwarded-Proto` can change the path of the request, the handler gives `400`
/// and does not call the app. See `unsafeUriHeaderOf`.
shelf.Handler toShelf(
  App<Object?, Object?> app, {
  AfterResponseQueue? afterResponse,
  ClientIp clientIp = const ClientIp.socket(),
}) {
  final queue = afterResponse ?? AfterResponseQueue();
  return (request) async {
    if (unsafeUriHeaderOf(connectionViewOf(request).headers) != null) {
      return toShelfResponse(const RawResponse(status: 400).closing());
    }
    final body = GuardedBody(request.read());
    final handled = await app.handle(fromShelf(request.change(body: body), clientIp: clientIp));
    final whole = await body.finish(wait: GuardedBody.waitAfter(handled.response.status, limit: app.unreadBodyWait));
    if (handled.afterResponse case final work?) queue.schedule(work);
    final response = whole ? handled.response : handled.response.closing();
    return toShelfResponse(response, writeTimeout: handled.writeTimeout);
  };
}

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
///   Else the server sends the stream with chunked transfer encoding.
/// - For a stream, no output buffer: the server sends each chunk when the stream gives it. A slow client makes the
///   server wait, so the stream is read only as fast as the client reads it.
/// - The [writeTimeout] in the context at `WriteGuard.contextKey`, if it is not `null`. `handleHttpRequest` reads it.
///
/// This function does not read a stream body, and it does not throw.
shelf.Response toShelfResponse(RawResponse response, {Duration? writeTimeout}) {
  final headers = <String, List<String>>{};
  for (final MapEntry(:key, :value) in response.headers.entries) {
    (headers[key.toLowerCase()] ??= []).add(value);
  }
  final body = response.body;
  final type = body.contentTypeFor(headers.remove('content-type')?.join(', '));
  if (type != null) headers['content-type'] = [type];
  if (body.contentEncoding case final encoding?) headers['content-encoding'] = [encoding];
  if (body.stream != null && body.length != null) headers['content-length'] = ['${body.length}'];
  return shelf.Response(
    response.status,
    body: body.stream ?? body.bytes,
    headers: headers,
    context: {
      if (body.stream != null) 'shelf.io.buffer_output': false,
      WriteGuard.contextKey: ?writeTimeout,
    },
  );
}
