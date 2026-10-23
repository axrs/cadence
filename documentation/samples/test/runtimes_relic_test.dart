import 'dart:convert';
import 'dart:io';

import 'package:cadence_doc_samples/concepts/architecture.dart';
import 'package:cadence_doc_samples/runtimes/relic.dart';
import 'package:relic/relic.dart' as relic show RelicAppIOServeEx;
import 'package:test/test.dart';

/// Sends `GET` [url], and gives the status and the body.
Future<(int, String)> _get(Uri url, [String method = 'GET']) async {
  final client = HttpClient();
  try {
    final response = await (await client.openUrl(method, url)).close();
    return (response.statusCode, await utf8.decodeStream(response));
  } finally {
    client.close(force: true);
  }
}

void main() {
  test('startRelic serves the app on a free port, and stops', () async {
    final server = (await startNotesOnRelic(NoteStore({'nte_1': const Note('Buy milk')}))).valueOrNull!;
    addTearDown(server.close);
    expect(await _get(server.url.resolve('/notes/nte_1')), (200, '{"text":"Buy milk"}'));
    expect(await server.stop(), isTrue);
  });

  test('a RelicApp serves its own routes, and the app under /api', () async {
    final app = buildNotesApp((notes: NoteStore({'nte_1': const Note('Buy milk')}))).valueOrNull!;
    final server = await websiteWithNotes(app).serve(port: 0);
    addTearDown(server.close);
    final base = Uri.parse('http://127.0.0.1:${server.port}');

    expect(await _get(base.resolve('/')), (200, 'Welcome'));
    expect(await _get(base.resolve('/api/notes/nte_1')), (200, '{"text":"Buy milk"}'));
    expect((await _get(base.resolve('/api/notes/nte_1'), 'DELETE')).$1, 405);
    expect((await _get(base.resolve('/api/nothing'))).$1, 404);
  });
}
