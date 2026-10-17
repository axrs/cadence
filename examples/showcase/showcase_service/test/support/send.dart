import 'dart:convert';

import 'package:cadence/cadence.dart';
import 'package:showcase_service/showcase_service.dart';

/// The showcase app, with no log output.
final app = buildShowcaseApp(
  const ShowcaseRoot(),
  observability: Observability(logs: LogPolicy.json(write: (_) {})),
).valueOrNull!;

/// Sends the request to the [app], with no server. The default `Accept` is JSON.
Future<RawResponse> send(HttpMethod method, String path, {Map<String, String> headers = const {}, String? body}) =>
    app.call(
      RawRequest(
        method: method,
        uri: Uri.parse(path),
        headers: Headers.of({'accept': 'application/json', ...headers}),
        body: body == null ? RequestBody.empty() : RequestBody.bytes(utf8.encode(body)),
        meta: const RequestMeta(requestId: 'req_1', source: 'test'),
      ),
    );

/// The body of the [response] as JSON.
Object? jsonOf(RawResponse response) => jsonDecode(utf8.decode(response.body.bytes!));
