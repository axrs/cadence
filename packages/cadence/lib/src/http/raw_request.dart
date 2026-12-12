/// The request that every adapter gives to the core.
library;

import 'package:cadence_contract/cadence_contract.dart';

import 'headers.dart';
import 'request_body.dart';
import 'request_id.dart';

/// Facts about a request that do not come from the HTTP message.
final class RequestMeta {
  /// Makes the facts of a request.
  const RequestMeta({
    required this.requestId,
    required this.source,
    this.deadline,
    this.traceId,
    this.clientIp,
    this.raw,
    this.mountPath = '',
    this.connectionId,
  });

  /// The id of the request: the Lambda request id, or an id that the adapter made.
  final RequestId requestId;

  /// The time when the runtime stops the request, or `null` if there is no deadline.
  final DateTime? deadline;

  /// The trace id from the X-Ray header or the W3C `traceparent` header, or `null`.
  final String? traceId;

  /// The adapter that made the request, for example `shelf`, `lambda:apigw-v2`, `dart_frog` or `test`.
  final String source;

  /// The IP address of the client, or `null` if the adapter does not know it.
  ///
  /// The adapter decides the address. On shelf, the `ClientIp` strategy decides it. On Lambda, API Gateway sets
  /// it. A client cannot change the address, except through the hops that the strategy trusts.
  final String? clientIp;

  /// The original event or request of the runtime, or `null`.
  ///
  /// Do not use it in a handler. It makes the handler depend on one runtime.
  final Object? raw;

  /// The path under which a host serves the app, for example `/api`, or the empty text.
  ///
  /// The routes of the app match the path without this prefix ([RawRequest.routePath]). The URI of the request
  /// keeps the full path, so the logs and the links of the app show the path that the client used. The value
  /// starts with `/` and does not end with `/`.
  final String mountPath;

  /// The id of the WebSocket connection that the runtime gave, or `null`.
  ///
  /// On AWS Lambda, API Gateway gives the id of the connection with the open. On a server, the value is `null`, and
  /// the engine makes the id of a new connection.
  final String? connectionId;

  /// Gives these facts with the request id [requestId].
  RequestMeta withRequestId(String requestId) => _copy(requestId: requestId);

  /// Gives these facts with the trace id [traceId].
  RequestMeta withTraceId(String traceId) => _copy(traceId: traceId);

  /// Gives these facts with the deadline [deadline].
  RequestMeta withDeadline(DateTime deadline) => _copy(deadline: deadline);

  /// Gives these facts with each given value. A value that is `null` keeps the value of these facts.
  RequestMeta _copy({String? requestId, DateTime? deadline, String? traceId}) => .new(
    requestId: RequestId(requestId ?? this.requestId),
    source: source,
    deadline: deadline ?? this.deadline,
    traceId: traceId ?? this.traceId,
    clientIp: clientIp,
    raw: raw,
    mountPath: mountPath,
    connectionId: connectionId,
  );
}

/// The claims of an identity that a system before the app verified, for example an API Gateway authorizer.
final class Principal {
  /// Makes a principal with the [subject] and the [claims].
  const Principal({this.subject, this.claims = const {}});

  /// The subject, for example the `sub` claim of a JWT, or `null`.
  final String? subject;

  /// All claims of the identity.
  final Map<String, Object?> claims;
}

/// A request in the neutral form of cadence. Every adapter changes its request into this form.
final class RawRequest {
  /// Makes a request.
  RawRequest({
    required this.method,
    required this.uri,
    required this.headers,
    required this.body,
    required this.meta,
    this.pathParameters = const {},
    this.principal,
  });

  /// The method of the request.
  final HttpMethod method;

  /// The path and the query of the request. The host is optional.
  final Uri uri;

  /// The headers of the request.
  final Headers headers;

  /// The body of the request.
  final RequestBody body;

  /// The path parameters that the runtime found, for example API Gateway or dart_frog. Otherwise the route table
  /// finds them.
  final Map<String, String> pathParameters;

  /// The identity that a system before the app verified, or `null`.
  final Principal? principal;

  /// The facts of the request that do not come from the HTTP message.
  final RequestMeta meta;

  /// The path that the routes of the app match: the path of the [uri] without the [RequestMeta.mountPath].
  ///
  /// If the path is the mount path, the result is `/`. If the path does not start with the mount path, the result
  /// is the full path.
  String get routePath {
    final path = uri.path;
    final mount = meta.mountPath;
    if (mount.isEmpty) return path;
    if (path == mount) return '/';
    return path.startsWith('$mount/') ? path.substring(mount.length) : path;
  }

  /// Returns the value of the header [name], or `null` if the request does not have it.
  ///
  /// If the header has more than one value, this method joins the values with `, `, as RFC 9110 tells. The result
  /// is the same for repeated headers and for one header with a list of values. For `Cookie`, use [cookies].
  String? header(String name) {
    final values = headers.values(name);
    return values.isEmpty ? null : values.join(', ');
  }

  /// The cookies of the request, from all `Cookie` headers.
  ///
  /// If a name occurs more than one time, the first value applies. A value in double quotes loses the quotes. A
  /// part without `=` is ignored.
  Map<String, String> get cookies {
    final cookies = <String, String>{};
    for (final header in headers.values('cookie')) {
      for (final part in header.split(';')) {
        final at = part.indexOf('=');
        if (at < 1) continue;
        final name = part.substring(0, at).trim();
        var value = part.substring(at + 1).trim();
        if (value.length >= 2 && value.startsWith('"') && value.endsWith('"')) {
          value = value.substring(1, value.length - 1);
        }
        if (name.isNotEmpty) cookies.putIfAbsent(name, () => value);
      }
    }
    return Map.unmodifiable(cookies);
  }

  /// Returns a copy of this request with other [pathParameters] or another [principal].
  // The engine changes only these fields of a request. The method, the URI, the headers and the body do not change.
  // ignore: avoid-incomplete-copy-with
  RawRequest copyWith({Map<String, String>? pathParameters, Principal? principal, RequestMeta? meta}) => .new(
    method: method,
    uri: uri,
    headers: headers,
    body: body,
    meta: meta ?? this.meta,
    pathParameters: pathParameters ?? this.pathParameters,
    principal: principal ?? this.principal,
  );
}
