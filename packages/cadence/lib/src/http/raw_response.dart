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
