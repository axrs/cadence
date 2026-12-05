import 'dart:convert';

import 'package:cadence/cadence.dart';
import 'package:showcase_service/showcase_service.dart';

/// The showcase app, with no log output.
final app = buildShowcaseApp(
  ShowcaseRoot(),
  observability: Observability(logs: LogPolicy.json(write: (_) {})),
).valueOrNull!;

/// Sends the request to the [app], with no server, from the address [ip]. The default `Accept` is JSON.
Future<RawResponse> send(
  HttpMethod method,
  String path, {
  Map<String, String> headers = const {},
  String? body,
  String ip = '203.0.113.1',
}) => app(
  RawRequest(
    method: method,
    uri: Uri.parse(path),
    headers: Headers.of({'accept': 'application/json', ...headers}),
    body: body == null ? RequestBody.empty() : RequestBody.bytes(utf8.encode(body)),
    meta: RequestMeta(requestId: const RequestId('req_1'), source: 'test', clientIp: ip),
  ),
);

/// The body of the [response] as JSON.
Object? jsonOf(RawResponse response) => jsonDecode(utf8.decode(response.body.bytes!));
