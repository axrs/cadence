/// The WebSocket events of an API Gateway WebSocket API.
library;

import 'dart:convert';
import 'dart:io';

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';

import 'api_gateway_v1_format.dart';
import 'event_format.dart';
import 'invocation.dart';
import 'lambda_runtime.dart';

/// Chooses the socket endpoint that an API Gateway WebSocket API serves.
///
/// One WebSocket API serves one socket endpoint. The `$connect` event has no path. Thus each path parameter
/// of the endpoint comes from the query parameter with the same name: `wss://<api>/<stage>?room=lobby` opens
/// `/chat/lobby` of the endpoint `/chat/:room`.
final class WebSocketEvents {
  /// Serves the socket endpoint with the name [endpoint]. If [endpoint] is `null`, serves the only socket endpoint.
  const WebSocketEvents({this.endpoint});

  /// Serves the socket endpoint that the environment variable [variable] names.
  ///
  /// If the variable is not set, serves the only socket endpoint of the app.
  factory WebSocketEvents.fromEnvironment({Map<String, String>? environment}) {
    final name = (environment ?? Platform.environment)[variable];
    return WebSocketEvents(endpoint: name == null || name.isEmpty ? null : name);
  }

  /// The environment variable with the name of the socket endpoint.
  static const variable = 'CADENCE_SOCKET_ENDPOINT';

  /// The name of the socket endpoint, or `null` for the only socket endpoint of the app.
  final String? endpoint;

  /// Gives the socket endpoint of the [app], or `null` if the app has no socket endpoint.
  ///
  /// If [endpoint] names no socket endpoint, gives a `Fail`. If [endpoint] is `null` and the app has more than one
  /// socket endpoint, gives a `Fail`.
  Checked<Endpoint<Object?>?> socketOf(App<Object?, Object?> app) {
    final sockets = [
      for (final route in app.routes)
        if (route.endpoint.isSocket) route.endpoint,
    ];
    if (endpoint case final name?) return _named(name, sockets);
    if (sockets.length <= 1) return Pass(sockets.firstOrNull);
    return _environmentIssue(const Required(), 'The app has more than one socket endpoint. Name one.');
  }

  static Checked<Endpoint<Object?>?> _named(String name, List<Endpoint<Object?>> sockets) {
    for (final socket in sockets) {
      if (socket.name == name) return Pass(socket);
    }
    return _environmentIssue(const NotFound('socket endpoint'), 'The app has no socket endpoint with the name $name.');
  }

  static Fail<Never> _environmentIssue(IssueKind kind, String reason) =>
      Fail(Issues.single(kind, at: IssuePath.root / 'environment' / variable, hint: Because(reason)));

  @override
  String toString() => 'WebSocketEvents(${endpoint ?? 'the only socket endpoint'})';
}

/// The kinds of the events of an API Gateway WebSocket API.
enum WebSocketEventType {
  /// The route `$connect`: the open of a socket.
  connect,

  /// The route `$default`, or a route of the route selection expression: a message from the client.
  message,

  /// The route `$disconnect`: the close of a socket.
  disconnect,
}

/// Gives the kind of the WebSocket [event], or `null` if the [event] is not an event of a WebSocket API.
WebSocketEventType? webSocketEventTypeOf(Map<String, Object?>? event) {
  final context = objectAt('requestContext', event);
  if (textAt('connectionId', context) == null) return null;
  return switch (textAt('eventType', context)) {
    'CONNECT' => .connect,
    'MESSAGE' => .message,
    'DISCONNECT' => .disconnect,
    _ => null,
  };
}

/// Answers an event of an API Gateway WebSocket API with the [app].
///
/// The [socket] is the socket endpoint that the WebSocket API serves. Each event is one run of the engine:
///
/// - `$connect` goes through the decision diagram. A `101` gives the status `200`, and API Gateway opens the socket.
///   Another response refuses the open.
/// - A message goes to `SocketRunner.message`. A refused message gets an `error` message on the socket.
/// - `$disconnect` goes to `SocketRunner.close`.
Future<Checked<LambdaReply>> answerWebSocket(
  App<Object?, Object?> app,
  Invocation invocation, {
  required Endpoint<Object?>? socket,
}) async {
  final event = invocation.event ?? const <String, Object?>{};
  final id = ConnectionId(textAt('connectionId', objectAt('requestContext', event)) ?? '');
  switch (webSocketEventTypeOf(event)) {
    case .connect:
      return _connect(app, invocation, socket: socket);
    case .message:
      await app.socketRunner.message(id, _textOf(event), deadline: invocation.deadline);
      return const Pass(LambdaReply(_accepted));
    case .disconnect:
      await app.socketRunner.close(id, deadline: invocation.deadline);
      return const Pass(LambdaReply(_accepted));
    case null:
      return malformedEvent('The event is not an event of a WebSocket API.');
  }
}

const _accepted = {'statusCode': 200};

Future<Checked<LambdaReply>> _connect(
  App<Object?, Object?> app,
  Invocation invocation, {
  required Endpoint<Object?>? socket,
}) async {
  final event = invocation.event ?? const <String, Object?>{};
  final request = switch (socket) {
    null => Fail<RawRequest>(Issues.single(const NotFound('socket endpoint'))),
    final endpoint => _openRequest(invocation, endpoint),
  };
  final (response, afterResponse) = switch (request) {
    Pass(:final value) => _partsOf(await app.handle(value)),
    Fail(:final issues) => (_problem(app.namespace, invocation, issues), null),
  };
  if (response.status == 101) return Pass(LambdaReply(_accepted, afterResponse: afterResponse));
  final encoded = await const ApiGatewayV1Format().encode(event, response);
  return encoded.map((value) => LambdaReply(value, afterResponse: afterResponse));
}

(RawResponse, Future<void> Function()?) _partsOf(Handled handled) => (handled.response, handled.afterResponse);

Checked<RawRequest> _openRequest(Invocation invocation, Endpoint<Object?> socket) {
  final event = invocation.event ?? const <String, Object?>{};
  final context = objectAt('requestContext', event);
  final query = textsOf(objectAt('queryStringParameters', event));
  return _pathOf(socket.path, query).map(
    (path) => RawRequest(
      method: .get,
      uri: absoluteUri(_uriOf(path, socket.path, query), scheme: 'https', host: textAt('domainName', context)),
      headers: multiValueHeadersOf(event).set('upgrade', 'websocket'),
      body: RequestBody.empty(),
      meta: invocation.meta(
        source: 'lambda:apigw-websocket',
        clientIp: textAt('sourceIp', objectAt('identity', context)),
        raw: event,
        connectionId: textAt('connectionId', context),
      ),
    ),
  );
}

/// Gives the [template] with each path parameter from the [query]. A parameter that is not in the [query] is an
/// issue.
Checked<String> _pathOf(String template, Map<String, String> query) {
  final missing = [
    for (final name in _parametersOf(template))
      if (query[name] == null) Issue(const Required(), source: .query, at: IssuePath.root / name),
  ];
  if (missing case [final first, ...final rest]) return Fail(Issues.of(first, rest: rest));
  return Pass(
    [
      for (final segment in template.split('/'))
        segment.startsWith(':') ? Uri.encodeComponent(query[segment.substring(1)] ?? '') : segment,
    ].join('/'),
  );
}

/// Gives the [path] with the parameters of the [query] that are not path parameters of the [template].
Uri _uriOf(String path, String template, Map<String, String> query) {
  final parameters = _parametersOf(template).toSet();
  final rest = {
    for (final MapEntry(:key, :value) in query.entries)
      if (!parameters.contains(key)) key: value,
  };
  return Uri(path: path, queryParameters: rest.isEmpty ? null : rest);
}

List<String> _parametersOf(String template) => [
  for (final segment in template.split('/'))
    if (segment.startsWith(':')) segment.substring(1),
];

RawResponse _problem(String namespace, Invocation invocation, Issues issues) => RawResponse(
  status: issues.status,
  headers: Headers.of({'x-request-id': invocation.requestId}),
  body: EncodedBody.bytes(
    utf8.encode(jsonEncode(Problem.toData(issues, requestId: invocation.requestId, namespace: namespace))),
    contentType: 'application/problem+json',
  ),
);

/// Gives the text of a message. If API Gateway encoded the message as base64, decodes it as UTF-8.
String _textOf(Map<String, Object?> event) {
  final body = textAt('body', event) ?? '';
  if (event['isBase64Encoded'] != true) return body;
  try {
    return utf8.decode(base64Decode(body), allowMalformed: true);
  } on FormatException {
    return body;
  }
}
