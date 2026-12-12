/// The `SocketSender` of an API Gateway WebSocket API: `PostToConnection` and `DeleteConnection`.
library;

import 'dart:convert';
import 'dart:io';

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';

import 'aws_client_parts.dart';
import 'aws_endpoint.dart';
import 'sig_v4.dart';

/// Sends the messages of the sockets of an API Gateway WebSocket API, through its Management API.
///
/// `send` calls `PostToConnection`, and `close` calls `DeleteConnection`. If API Gateway answers `410 Gone`, the
/// socket is closed already. Then the sender removes the connection from the [store].
final class ApiGatewaySockets implements SocketSender {
  /// Makes the sender with the callback URL [endpoint] of the WebSocket API, for example
  /// `https://<api-id>.execute-api.<region>.amazonaws.com/<stage>`.
  ApiGatewaySockets({
    required this.signer,
    required this.endpoint,
    this.store,
    DateTime Function()? clock,
    HttpClient? http,
  }) : _clock = clock ?? DateTime.now,
       _http = http ?? HttpClient();

  /// Makes the sender from the [environment]: the credentials, the region, and the callback URL in [variable].
  ///
  /// If a value is not set or not correct, gives a `Fail` with each issue.
  static Checked<ApiGatewaySockets> fromEnvironment({ConnectionStore? store, Map<String, String>? environment}) {
    final values = environment ?? Platform.environment;
    final endpoint = AwsEndpoint.of(values, 'APIGATEWAYMANAGEMENTAPI');
    if (endpoint == null) return _noEndpoint;
    return awsClientParts(
      values,
      service: 'execute-api',
      variable: 'APIGATEWAYMANAGEMENTAPI',
      aws: (_) => endpoint,
    ).map((parts) => ApiGatewaySockets(signer: parts.signer, endpoint: parts.endpoint, store: store, http: parts.http));
  }

  /// The variable with the callback URL of the WebSocket API.
  static const variable = 'AWS_ENDPOINT_URL_APIGATEWAYMANAGEMENTAPI';

  static final _noEndpoint = Fail<Never>(
    Issues.single(
      const Required(),
      at: IssuePath.root / 'environment' / variable,
      hint: const Because('Set the variable to the callback URL of the WebSocket API, with its stage.'),
    ),
  );

  /// The signer, for the service `execute-api`.
  final SigV4 signer;

  /// The callback URL of the WebSocket API, with its stage.
  final Uri endpoint;

  /// The store of the connections. If API Gateway answers `410 Gone`, the sender removes the connection from it.
  final ConnectionStore? store;

  final DateTime Function() _clock;

  final HttpClient _http;

  @override
  Future<Checked<void>> send(ConnectionId id, String text) async =>
      switch (await _call('POST', id, utf8.encode(text))) {
        Pass(value: 200) => Checked.ok,
        Pass(value: 410) => _gone(id, const NotFound('connection')),
        Pass(:final value) => _failed(value),
        Fail(:final issues) => Fail(issues),
      };

  @override
  Future<Checked<void>> close(ConnectionId id) async => switch (await _call('DELETE', id, const [])) {
    Pass(value: 200 || 204) => Checked.ok,
    Pass(value: 410) => _gone(id, null),
    Pass(:final value) => _failed(value),
    Fail(:final issues) => Fail(issues),
  };

  /// Removes the connection [id] from the [store]. If [kind] is not `null`, gives a `Fail` with it.
  Future<Checked<void>> _gone(ConnectionId id, IssueKind? kind) async {
    final removed = await store?.remove(id) ?? Checked.ok;
    if (removed case Fail(:final issues)) return Fail(issues);
    if (kind == null) return Checked.ok;
    return Fail(Issues.single(kind, hint: Because('API Gateway closed the connection $id.')));
  }

  static Fail<Never> _failed(int status) =>
      Fail(Issues.single(UpstreamFailed('execute-api', cause: 'status $status', upstreamStatus: status)));

  /// Gives the URL of the connection [id]. Each segment is encoded, because AWS signs the path that the request
  /// sends.
  Uri _urlOf(ConnectionId id) {
    final stage = endpoint.path.endsWith('/') ? endpoint.path.substring(0, endpoint.path.length - 1) : endpoint.path;
    return endpoint.replace(path: '$stage/${awsEncode('@connections')}/${awsEncode(id)}');
  }

  /// Calls the Management API for the connection [id], and gives the status of the response.
  Future<Checked<int>> _call(String method, ConnectionId id, List<int> body) async {
    final url = _urlOf(id);
    final headers = {if (body.isNotEmpty) 'content-type': 'application/octet-stream'};
    try {
      final signed = signer.signHeaders(method: method, url: url, at: _clock(), headers: headers, body: body);
      final request = await _http.openUrl(method, url);
      for (final MapEntry(:key, :value) in {...headers, ...signed}.entries) {
        request.headers.set(key, value, preserveHeaderCase: true);
      }
      request.contentLength = body.length;
      request.add(body);
      final response = await request.close();
      await response.drain<void>();
      return Pass(response.statusCode);
    } on Object catch (error) {
      return Fail(Issues.single(UpstreamFailed('execute-api', cause: error)));
    }
  }

  @override
  String toString() => 'ApiGatewaySockets($endpoint)';
}
