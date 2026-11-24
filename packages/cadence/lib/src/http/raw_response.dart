/// The response that the core gives to every adapter.
library;

import 'encoded_body.dart';
import 'headers.dart';
import 'status_class.dart';

/// A response in the neutral form of cadence. Every adapter changes this form into the response of its runtime.
final class RawResponse {
  /// Makes a response with the [status], the [headers] and the [body].
  const RawResponse({required this.status, this.headers = const Headers.empty(), this.body = EncodedBody.empty});

  /// The HTTP status.
  final int status;

  /// The headers of the response, without the headers of the [body].
  ///
  /// An adapter adds `Content-Type` and `Content-Encoding` from the [body].
  final Headers headers;

  /// The bytes and the content type that a codec made.
  final EncodedBody body;

  /// Gives the response with the header `Connection: close`.
  ///
  /// A server sends it when the client did not send the whole body in time. Then the server closes the connection
  /// after the response, and does not read the rest of the body as a next request.
  RawResponse closing() => .new(status: status, headers: headers.set('connection', 'close'), body: body);

  /// Gives the headers to send on the wire, by lowercase name. Each adapter sends these headers.
  ///
  /// The result has:
  ///
  /// - Each value of each header, grouped by the lowercase name. A repeated header, for example `Set-Cookie`, keeps
  ///   all its values, in their sequence.
  /// - The `Content-Type` of the [body], as one value at the end. If the headers also have a `Content-Type`, the
  ///   body decides the value with `EncodedBody.contentTypeFor`. If there is no type, the result has no
  ///   `Content-Type`.
  /// - The `Content-Encoding` of the [body], if it has one. This value replaces a `Content-Encoding` of the headers.
  ///
  /// The result is a new map, thus an adapter can change it. An adapter removes the headers that its library
  /// writes, for example `Content-Length`. This method does not throw.
  Map<String, List<String>> wireHeaders() {
    final wire = headers.toMap();
    final type = body.contentTypeFor(wire.remove('content-type')?.join(', '));
    return {
      ...wire,
      if (type != null) 'content-type': [type],
      if (body.contentEncoding case final encoding?) 'content-encoding': [encoding],
    };
  }

  /// The class of the status.
  StatusClass get statusClass => StatusClass.of(status);

  /// Whether the status is from 200 to 299.
  bool get isSuccess => statusClass == .success;

  /// Whether the status is from 400 to 499.
  bool get isClientError => statusClass == .clientError;

  /// Whether the status is from 500 to 599.
  bool get isServerError => statusClass == .serverError;

  @override
  String toString() =>
      'RawResponse($status, ${body.contentType ?? 'no content type'}, ${body.length == null ? 'a stream' : '${body.length} bytes'})';
}
