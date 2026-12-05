/// The parts of a request that a `RequestContract` reads: the decoded body, the path, the query and the headers.
library;

import 'request_contract.dart';

/// What the request contract permits for the body of a request.
enum BodyRule {
  /// The request must not have a body. A body is an `UnknownField` at `/body`.
  none,

  /// The request can have a body.
  optional,

  /// The request must have a body. If there is no body, the issue is `Required` at `/body`.
  required,
}

/// The body of a request, after a codec decoded it into Data.
final class DecodedBody {
  /// Makes the body with the [data].
  ///
  /// If the codec gives only texts, for example a form, set [textOnly] to `true`. Then the reader parses the body
  /// with `Coercion.fromText`.
  const DecodedBody(this.data, {this.textOnly = false});

  /// The Data that the codec gave. It can be `null`, for example for the JSON body `null`.
  final Object? data;

  /// Whether the Data has only texts.
  final bool textOnly;
}

/// The parts of a request that a [RequestContract] reads on the server.
///
/// The engine makes these parts from the request. The names of the [headers] are in lower case. A query parameter or
/// a header that occurs more than one time has more than one value.
final class RequestParts {
  /// Makes the parts of a request.
  const RequestParts({
    this.path = const {},
    this.query = const {},
    this.headers = const {},
    this.cookies = const {},
    this.body,
  });

  /// The parameters of the path template, for example `{'productId': 'prd_1'}`.
  final Map<String, String> path;

  /// The parameters of the query string, with all the values of each name.
  final Map<String, List<String>> query;

  /// The headers, with all the values of each name. The names are in lower case.
  final Map<String, List<String>> headers;

  /// The cookies, by name.
  final Map<String, String> cookies;

  /// The decoded body, or `null` if the request has no body. A request with an empty body has no body.
  final DecodedBody? body;
}

/// The parts of a request that a client sends. A [RequestContract] makes them with its `toRequest` function.
final class ClientRequestParts {
  /// Makes the parts of a request.
  const ClientRequestParts({this.path = const {}, this.query = const {}, this.headers = const {}, this.body});

  /// The values of the parameters of the path template.
  final Map<String, String> path;

  /// The parameters of the query string. A value is a `String`, or a `List<String>` for a repeated parameter.
  final Map<String, Object> query;

  /// The headers.
  final Map<String, String> headers;

  /// The Data of the body, or `null` if the request has no body. The client encodes it with a codec.
  final Object? body;
}
