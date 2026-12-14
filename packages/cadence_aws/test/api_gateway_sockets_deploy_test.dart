// A deploy test on real AWS. It runs only if CADENCE_AWS_DEPLOY is 1, with the credentials and the region of AWS in
// the environment. It makes one WebSocket API with a MOCK integration, and deletes it at the end.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:cadence/cadence.dart';
import 'package:cadence_aws/cadence_aws.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:test/test.dart';

final _environment = Platform.environment;

final String? _skip = _environment['CADENCE_AWS_DEPLOY'] == '1'
    ? null
    : 'set CADENCE_AWS_DEPLOY=1 and the AWS credentials to run on AWS';

/// A client of the API Gateway v2 control plane, for the API of the test.
final class _ControlPlane {
  _ControlPlane(this.signer, this.region);

  final SigV4 signer;
  final String region;
  final _http = HttpClient();

  /// Calls the control plane. Gives the status and the JSON of the answer.
  Future<(int, Map<String, Object?>)> call(String method, String path, [Map<String, Object?>? input]) async {
    final url = Uri.parse('https://apigateway.$region.amazonaws.com$path');
    final body = input == null ? const <int>[] : utf8.encode(jsonEncode(input));
    final headers = {if (input != null) 'content-type': 'application/json'};
    final signed = signer.signHeaders(method: method, url: url, at: DateTime.now(), headers: headers, body: body);
    final request = await _http.openUrl(method, url);
    ({...headers, ...signed}).forEach((key, value) => request.headers.set(key, value, preserveHeaderCase: true));
    request.add(body);
    final response = await request.close();
    final text = await utf8.decodeStream(response);
    return (response.statusCode, text.isEmpty ? <String, Object?>{} : jsonDecode(text) as Map<String, Object?>);
  }

  /// Calls the control plane, and fails the test if the status is not 2xx.
  Future<Map<String, Object?>> ok(String method, String path, [Map<String, Object?>? input]) async {
    final (status, output) = await call(method, path, input);
    if (status ~/ 100 != 2) fail('$method $path gave $status: $output');
    return output;
  }

  void close() => _http.close(force: true);
}

/// Makes a WebSocket API whose route `$default` answers each message with the id of the connection. Gives the id
/// of the API and its URL. Gives the id to [made] first, so that the teardown can delete a part of an API.
Future<({String id, String url})> _makeApi(
  _ControlPlane plane,
  String stage, {
  required void Function(String id) made,
}) async {
  final api = await plane.ok('POST', '/v2/apis', {
    'name': 'cadence-sk2-deploy-test',
    'protocolType': 'WEBSOCKET',
    'routeSelectionExpression': r'$request.body.action',
  });
  final id = '${api['apiId']}';
  made(id);
  final integrationId = await _mockIntegration(plane, id);
  await plane.ok('POST', '/v2/apis/$id/integrations/$integrationId/integrationresponses', {
    'integrationResponseKey': r'$default',
    'responseTemplates': {r'$default': r'{"id": "$context.connectionId"}'},
    'templateSelectionExpression': r'\$default',
  });
  // The API has no route `$connect`, so API Gateway accepts each open.
  final route = await plane.ok('POST', '/v2/apis/$id/routes', {
    'routeKey': r'$default',
    'target': 'integrations/$integrationId',
    'routeResponseSelectionExpression': r'$default',
  });
  await plane.ok('POST', '/v2/apis/$id/routes/${route['routeId']}/routeresponses', {'routeResponseKey': r'$default'});
  await plane.ok('POST', '/v2/apis/$id/stages', {'stageName': stage});
  await plane.ok('POST', '/v2/apis/$id/deployments', {'stageName': stage});
  return (id: id, url: '${api['apiEndpoint']}/$stage');
}

/// Makes a MOCK integration that gives the status 200. Gives its id.
Future<String> _mockIntegration(_ControlPlane plane, String api) async {
  final integration = await plane.ok('POST', '/v2/apis/$api/integrations', {
    'integrationType': 'MOCK',
    'requestTemplates': {r'$default': '{"statusCode": 200}'},
    'templateSelectionExpression': r'\$default',
  });
  return '${integration['integrationId']}';
}

/// Connects to the [url], and asks for the id of the connection. A new deployment can need some seconds, so the
/// client tries again for 90 seconds. Gives the socket, its messages and the id.
Future<(WebSocket, StreamIterator<Object?>, ConnectionId)> _connect(String url) async {
  for (var attempt = 0; ; attempt++) {
    WebSocket? socket;
    try {
      final opened = socket = await WebSocket.connect(url);
      final received = StreamIterator<Object?>(opened);
      opened.add('{"action": "whoami"}');
      if (await received.moveNext().timeout(const Duration(seconds: 5))) {
        return (opened, received, ConnectionId('${(jsonDecode('${received.current}') as Map)['id']}'));
      }
      throw StateError('API Gateway closed the socket');
    } on Object {
      await socket?.close();
      if (attempt == 15) rethrow;
      await Future<void>.delayed(const Duration(seconds: 1));
    }
  }
}

void main() {
  group('ApiGatewaySockets on AWS', skip: _skip, () {
    const stage = 'live';
    late _ControlPlane plane;
    late ({String id, String url}) api;
    String? apiId;
    WebSocket? client;
    late StreamIterator<Object?> received;
    late InMemoryConnectionStore store;
    late ApiGatewaySockets sockets;
    late ConnectionId id;

    setUpAll(() async {
      final keys = AwsCredentials.fromEnvironment(environment: _environment).valueOrNull!;
      final region = AwsCredentials.regionFromEnvironment(environment: _environment).valueOrNull!;
      plane = _ControlPlane(SigV4(keys, region: region, service: 'apigateway'), region);
      api = await _makeApi(plane, stage, made: (id) => apiId = id);
      final (opened, messages, connection) = await _connect(api.url);
      (client, received, id) = (opened, messages, connection);
      store = InMemoryConnectionStore();
      await store.put(SocketConnection.of(id, endpoint: 'Chat', openedAt: DateTime.now().toUtc()));
      sockets = ApiGatewaySockets(
        signer: SigV4(keys, region: region, service: 'execute-api'),
        endpoint: Uri.parse(api.url.replaceFirst('wss://', 'https://')),
        store: store,
      );
    });

    tearDownAll(() async {
      await client?.close();
      final made = apiId;
      if (made == null) return plane.close();
      final (deleted, _) = await plane.call('DELETE', '/v2/apis/$made');
      final (status, _) = await plane.call('GET', '/v2/apis/$made');
      plane.close();
      expect((deleted, status), (204, 404), reason: 'the teardown must delete the API');
    });

    test('PostToConnection reaches the client, with the id encoded as AWS signs it', () async {
      expect(id, contains('='), reason: 'an id of API Gateway ends with =');
      expect(await sockets.send(id, '{"text":"hello"}'), isA<Pass<void>>());
      expect(await received.moveNext().timeout(const Duration(seconds: 30)), isTrue);
      expect(received.current, '{"text":"hello"}');
    });

    test('DeleteConnection closes the client, and a send then removes the gone connection', () async {
      expect(await sockets.close(id), isA<Pass<void>>());
      expect(await received.moveNext().timeout(const Duration(seconds: 30)), isFalse);
      final sent = await sockets.send(id, 'late');
      expect(sent.issuesOrNull?.first.code, 'cadence.not_found');
      expect(store.connections, isEmpty);
    });
  });
}
