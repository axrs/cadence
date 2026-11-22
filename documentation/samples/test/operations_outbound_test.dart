import 'dart:io';

import 'package:cadence/cadence.dart';
import 'package:cadence_doc_samples/operations/outbound_calls.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:test/test.dart';

/// An export that keeps each span.
final class _Spans extends SpanExport {
  final spans = <Span>[];

  @override
  void record(Span span) => spans.add(span);
}

void main() {
  late HttpServer archive;
  late HttpClient client;
  late List<HttpHeaders> received;
  late MkTelemetry telemetry;
  late _Spans spans;
  late MkApp<HttpClient> app;

  setUp(() async {
    received = [];
    archive = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    archive.listen((request) {
      received.add(request.headers);
      final found = request.uri.path == '/notes/nte_1';
      request.response.statusCode = found ? 200 : 503;
      if (!found) request.response.headers.set('retry-after', '30');
      request.response.write('Buy milk');
      request.response.close();
    });
    client = HttpClient();
    telemetry = MkTelemetry();
    spans = _Spans();
    final url = Uri.parse('http://${archive.address.host}:${archive.port}');
    app = MkApp(
      routes: [Route.of(getArchivedNote, (client) => GetArchivedNoteHandler(url, client))],
      dependencies: client,
      work: const UnitOfWork.none(reason: 'the archive is another service'),
      observability: Observability(
        logs: LogPolicy(outputs: [telemetry.logs.output]),
        metrics: telemetry.export,
        spans: spans,
      ),
    );
  });

  tearDown(() async {
    client.close(force: true);
    await archive.close(force: true);
  });

  test('the archive service gets the traceparent of the client span, and the trace records the call', () async {
    const caller = '00-4bf92f3577b34da6a3ce929d0e0e4736-00f067aa0ba902b7-01';
    final response = await app.send(
      MkRequest.get('/archive/nte_1').header('traceparent', caller).header('tracestate', 'vendor=abc'),
    );
    expect(response.status, 200);
    final client = spans.spans.singleWhere((span) => span.kind == SpanKind.client);
    expect(client.name, 'GET /notes/{noteId}');
    expect(client.traceId, '4bf92f3577b34da6a3ce929d0e0e4736');
    final headers = received.single;
    expect(headers.value('traceparent'), '00-${client.traceId}-${client.spanId}-01');
    expect(headers.value('tracestate'), 'vendor=abc');
    expect(headers.value('x-request-id'), isNotNull);

    final step = app.sent.last.trace.steps.whereType<OutboundCall>().single;
    expect((step.service, step.status, step.spanId), ('archive', 200, client.spanId));
    expect(telemetry.metrics.where((metric) => metric.name == StandardMetrics.clientDuration).single.dimensions, {
      'method': 'GET',
      'service': 'archive',
      'status': '2xx',
    });
    expectBoundedCardinality(telemetry);
  });

  test('a 503 of the archive service gives 503 with its Retry-After', () async {
    final response = await app.send(MkRequest.get('/archive/nte_2'));
    expect(response.status, 503);
    expect(response.headers['retry-after'], '30');
    expect(response, hasIssue(code: 'cadence.upstream_unavailable'));
    expect(spans.spans.singleWhere((span) => span.kind == SpanKind.client).error, isTrue);
  });
}
