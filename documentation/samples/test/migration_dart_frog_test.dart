import 'dart:convert';
import 'dart:io';

import 'package:cadence_doc_samples/migration/dart_frog_after.dart';
import 'package:cadence_doc_samples/migration/dart_frog_before.dart';
import 'package:dart_frog/dart_frog.dart';
import 'package:test/test.dart';

/// Serves the [handler] with `serve` of dart_frog, as `dart_frog dev` does, and gives a function that sends a
/// request and gives the status, the content type and the body.
Future<Future<(int, String?, Object?)> Function(String, String)> _serve(Handler handler) async {
  final server = await serve(handler, InternetAddress.loopbackIPv4, 0);
  final client = HttpClient();
  addTearDown(() async {
    client.close(force: true);
    await server.close(force: true);
  });
  return (String method, String path) async {
    final response = await (await client.open(method, '127.0.0.1', server.port, path)).close();
    final text = await utf8.decodeStream(response);
    return (response.statusCode, response.headers.contentType?.mimeType, text.isEmpty ? null : jsonDecode(text));
  };
}

/// Routes `/notes/<id>` to the file of the note and each other path to the catch-all, as dart_frog does.
Handler _routes(
  Future<Response> Function(RequestContext, String) note,
  Future<Response> Function(RequestContext, String)? other,
) => (context) {
  final segments = context.request.uri.pathSegments;
  if (segments.length == 2 && segments.first == 'notes') return note(context, segments.last);
  return other?.call(context, context.request.uri.path) ?? Response(statusCode: 404);
};

void main() {
  test('before: the file makes each status and each error itself', () async {
    final send = await _serve(beforeMiddleware(_routes(beforeNote, null)));
    final (ok, json, body) = await send('GET', '/notes/nte_1');
    expect((ok, json), (200, 'application/json'));
    expect(body, {'text': 'Buy milk'});
    expect((await send('GET', '/notes/nte_9')).$3, {'error': 'not found'});
    expect((await send('DELETE', '/notes/nte_1')).$1, 405);
  });

  test('after: the same success, and the errors are the problems of cadence', () async {
    final send = await _serve(afterMiddleware(_routes(afterNote, afterOther)));
    final (ok, json, body) = await send('GET', '/notes/nte_1');
    expect((ok, json), (200, 'application/json'));
    expect(body, {'text': 'Buy milk'});

    final (status, type, _) = await send('GET', '/notes/nte_9');
    expect((status, type), (404, 'application/problem+json'));
    expect((await send('DELETE', '/notes/nte_1')).$1, 405);
    expect(
      (await send('GET', '/nothing')).$2,
      'application/problem+json',
      reason: 'the catch-all gives the 404 of cadence',
    );
  });
}
