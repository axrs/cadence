import 'dart:io';

import 'package:cadence/cadence.dart';
import 'package:cadence_doc_samples/operations/outbound_calls.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:test/test.dart';

void main() {
  late HttpServer archive;
  late HttpClient client;
  late List<HttpHeaders> received;
  late MkApp<HttpClient> app;

  setUp(() async {
    received = [];
    archive = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    archive.listen((request) {
      received.add(request.headers);
      request.response
        ..statusCode = request.uri.path == '/notes/nte_1' ? 200 : 503
        ..write('Buy milk');
      request.response.close();
    });
    client = HttpClient();
    final url = Uri.parse('http://${archive.address.host}:${archive.port}');
    app = MkApp(
      routes: [Route.of(getArchivedNote, (client) => GetArchivedNoteHandler(url, client))],
      dependencies: client,
      work: const UnitOfWork.none(reason: 'the archive is another service'),
    );
  });

  tearDown(() async {
    client.close(force: true);
    await archive.close(force: true);
  });

  test('the archive service gets the trace of the request, in a new child span', () async {
    const caller = '00-4bf92f3577b34da6a3ce929d0e0e4736-00f067aa0ba902b7-01';
    final response = await app.send(
      MkRequest.get('/archive/nte_1').header('traceparent', caller).header('tracestate', 'vendor=abc'),
    );
    expect(response.status, 200);
    final headers = received.single;
    final traceparent = headers.value('traceparent')!;
    expect(traceparent, startsWith('00-4bf92f3577b34da6a3ce929d0e0e4736-'));
    expect(traceparent, isNot(caller));
    expect(headers.value('tracestate'), 'vendor=abc');
    expect(headers.value('x-request-id'), isNotNull);
  });

  test('a failed answer of the archive service gives 502', () async {
    final response = await app.send(MkRequest.get('/archive/nte_2'));
    expect(response.status, 502);
  });
}
