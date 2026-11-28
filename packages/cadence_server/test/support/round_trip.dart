/// A `dart:io` server and client for the tests of `fromHttpRequest` and `writeRawResponse`.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:cadence/cadence.dart';
import 'package:cadence_server/cadence_server.dart';

/// Opens a `dart:io` server that changes each request with [fromHttpRequest], and answers with [respond].
Future<(HttpServer, List<RawRequest>)> serve(
  RawResponse Function(RawRequest request) respond, {
  ClientIp clientIp = const ClientIp.socket(),
}) async {
  final server = await HttpServer.bind('localhost', 0);
  server.defaultResponseHeaders.clear();
  final seen = <RawRequest>[];
  // The test server answers each request on its own. The stream does not wait for the answer.
  // ignore: avoid-passing-async-when-sync-expected
  server.listen((request) async {
    final raw = fromHttpRequest(request, clientIp: clientIp);
    seen.add(raw);
    await raw.body.read().drain<void>();
    await writeRawResponse(request.response, respond(raw));
  });
  return (server, seen);
}

/// Sends [method] to [path] with [headers], and gives the response with its body as text.
Future<(HttpClientResponse, String)> send(
  HttpServer server,
  String method,
  String path, {
  Map<String, List<String>> headers = const {},
}) async {
  final client = HttpClient();
  try {
    final request = await client.openUrl(method, Uri.parse('http://localhost:${server.port}$path'));
    for (final MapEntry(:key, :value) in headers.entries) {
      request.headers.noFolding(key);
      for (final item in value) {
        request.headers.add(key, item);
      }
    }
    final response = await request.close();
    return (response, await response.transform(utf8.decoder).join());
  } finally {
    client.close();
  }
}
