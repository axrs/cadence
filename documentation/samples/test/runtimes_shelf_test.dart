import 'dart:io';

import 'package:cadence_doc_samples/concepts/architecture.dart';
import 'package:cadence_doc_samples/runtimes/shelf.dart';
import 'package:cadence_shelf/cadence_shelf.dart';
import 'package:shelf/shelf.dart' as shelf;
import 'package:test/test.dart';

/// Sends `GET` to [url] and gives the status.
Future<int> statusOf(Uri url) async {
  final client = HttpClient();
  try {
    final response = await (await client.getUrl(url)).close();
    await response.drain<void>();
    return response.statusCode;
  } finally {
    client.close();
  }
}

void main() {
  // #docregion test
  test('the admin routes are on their own port, and the main port gives 404 for them', () async {
    final admin = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final adminPort = admin.port;
    await admin.close();
    final server = (await startNotes(NoteStore({'nte_1': const Note('Buy milk')}), adminPort: adminPort)).valueOrNull!;
    addTearDown(server.close);

    expect(await statusOf(server.url.resolve('/notes/nte_1')), 200);
    expect(await statusOf(server.url.resolve('/_admin/health')), 404);
    expect(await statusOf(server.adminUrl!.resolve('/_admin/health')), 200);
    expect(await server.stop(), isTrue, reason: 'no request was open');
  });

  test('the proxy that you trust decides the address of the client', () {
    final view = ConnectionView(
      requestedUri: Uri(scheme: 'http', host: 'notes.test', path: '/notes/nte_1'),
      headers: {
        'x-forwarded-for': ['198.51.100.1, 203.0.113.7'],
      },
      socketAddress: '10.0.0.2',
    );
    expect(const ClientIp.socket().addressOf(view), '10.0.0.2');
    expect(const ClientIp.fromForwarded(trustedHops: 1).addressOf(view), '203.0.113.7');
  });
  // #enddocregion test

  test('a 404 of the notes goes to the website', () async {
    final app = (await buildNotes(NoteStore({}))).valueOrNull!;
    final handler = withWebsite(app, (_) => shelf.Response.ok('home'));
    final response = await handler(shelf.Request('GET', Uri.parse('http://notes.test/')));
    expect(await response.readAsString(), 'home');
  });
}
