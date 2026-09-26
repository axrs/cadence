/// The method of an HTTP request.
library;

/// The method of an HTTP request, for example `GET`.
///
/// Use the constants for the standard methods. Use [HttpMethod.new] for a method that is not standard. The value is
/// the upper-case token, as it is in the request line.
///
/// This type has the same constants as the `HttpMethod` of treble, and also [trace], [connect] and [query]. The
/// server must know [trace] and [connect] to give 405 or 501.
extension type const HttpMethod(String value) implements Object {
  /// The `GET` method.
  static const HttpMethod get = HttpMethod('GET');

  /// The `POST` method.
  static const HttpMethod post = HttpMethod('POST');

  /// The `PUT` method.
  static const HttpMethod put = HttpMethod('PUT');

  /// The `HEAD` method.
  static const HttpMethod head = HttpMethod('HEAD');

  /// The `DELETE` method.
  static const HttpMethod delete = HttpMethod('DELETE');

  /// The `OPTIONS` method.
  static const HttpMethod options = HttpMethod('OPTIONS');

  /// The `PATCH` method.
  static const HttpMethod patch = HttpMethod('PATCH');

  /// The `TRACE` method.
  static const HttpMethod trace = HttpMethod('TRACE');

  /// The `CONNECT` method.
  static const HttpMethod connect = HttpMethod('CONNECT');

  /// The `QUERY` method. It is safe and idempotent, as `GET` is, but the request has a body.
  ///
  /// Use it for a search that is too large or too complex for the query of a URI.
  static const HttpMethod query = HttpMethod('QUERY');
}
