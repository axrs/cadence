import 'dart:async';

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:test/test.dart';

/// An answer of the rates service in the test.
typedef _Answer = ({int status, String body});

/// Calls the rates service in a way that the id of the path chooses, and keeps the headers and the result.
final class _Rates extends ActionHandler<String> {
  _Rates(this.headers, this.results);
  final List<Map<String, String>> headers;
  final List<Checked<_Answer>> results;

  Future<_Answer> _answer(String id, Map<String, String> sent) async {
    headers.add(sent);
    return switch (id) {
      'slow' => throw TimeoutException('the rates service is slow'),
      'down' => throw const FormatException('the connection closed'),
      'bug' => throw StateError('a bug of the app'),
      'busy' => (status: 503, body: ''),
      _ => (status: 200, body: '1.1'),
    };
  }

  @override
  Future<Reply> handle(String incoming, RequestContext ctx) async {
    final result = await ctx.outbound(
      'rates',
      method: incoming == 'odd' ? const HttpMethod('BREW') : HttpMethod.get,
      route: '/rates/{currency}',
      status: (answer) => answer.status,
      requestId: true,
      (headers) => _answer(incoming, headers),
    );
    results.add(result);
    return const Reply.noContent();
  }
}

Checked<String> _readId(RequestReader r) {
  final id = r.path('id', const TextRule());
  return r.build(() => id.value);
}

const _endpoint = Endpoint<String>(
  name: 'Convert',
  method: HttpMethod.get,
  path: '/convert/:id',
  incoming: RequestContract<String>(name: 'IncomingConvert', read: _readId),
  authentication: .none,
  responses: {},
);

/// An export that keeps each span.
final class _Spans implements SpanExport {
  final spans = <Span>[];

  @override
  void record(Span span) => spans.add(span);
}

void main() {
  late List<Map<String, String>> headers;
  late List<Checked<_Answer>> results;
  late _Spans spans;
  late MkTelemetry telemetry;
  late App<String, String> app;

  setUp(() {
    headers = [];
    results = [];
    spans = _Spans();
    telemetry = MkTelemetry();
    app = App.build<String, String>(
      routes: [Route.of(_endpoint, (_) => _Rates(headers, results))],
      root: 'deps',
      work: const UnitOfWork.none(reason: 'a test of the outbound calls'),
      observability: Observability(
        logs: LogPolicy(outputs: [telemetry.logs.output]),
        metrics: telemetry.export,
        spans: spans,
      ),
    ).valueOrNull!;
  });

  Future<Handled> send(String id) => app.handle(
    RawRequest(
      method: HttpMethod.get,
      uri: Uri.parse('/convert/$id'),
      headers: Headers.of({'traceparent': '00-4bf92f3577b34da6a3ce929d0e0e4736-00f067aa0ba902b7-01'}),
      body: RequestBody.empty(),
      meta: const RequestMeta(requestId: RequestId('req_1'), source: 'test'),
    ),
  );

  OutboundCall stepOf(Handled handled) => handled.trace.steps.whereType<OutboundCall>().single;

  group('a call that passes', () {
    late Handled handled;
    late OutboundCall step;
    late SpanContext server;
    late Span client;
    setUp(() async {
      handled = await send('ok');
      step = stepOf(handled);
      server = handled.trace.span;
      client = spans.spans.singleWhere((span) => span.kind == .client);
    });

    test('gives the result of the call', () {
      expect(results.single.valueOrNull, (status: 200, body: '1.1'));
    });

    test('records a step in the trace', () {
      expect(
        (step.service, step.method, step.route, step.status, step.issues),
        ('rates', HttpMethod.get, '/rates/{currency}', 200, null),
      );
    });

    test('gets the headers of its own span', () {
      expect(headers.single, {'traceparent': '00-${server.traceId}-${step.spanId}-01', 'x-request-id': 'req_1'});
      expect(step.spanId, isNot(server.spanId));
    });

    test('gives a client span, a child of the server span', () {
      expect((client.name, client.error), ('GET /rates/{currency}', false));
      expect((client.traceId, client.spanId, client.parentSpanId), (server.traceId, step.spanId, server.spanId));
      expect(client.end.difference(client.start), step.took);
    });

    test('gives the attributes of the client span', () {
      expect(client.attributes, {
        'http.request.method': 'GET',
        'url.template': '/rates/{currency}',
        'peer.service': 'rates',
        'http.response.status_code': 200,
      });
    });

    test('gives one metric of the duration, with bounded dimensions', () {
      final dimensions = {'service': 'rates', 'method': 'GET', 'status': '2xx'};
      expect(telemetry.metric(StandardMetrics.clientDuration, dimensions: dimensions), greaterThanOrEqualTo(0));
      expect(telemetry.metrics.where((metric) => metric.name == StandardMetrics.clientDuration), hasLength(1));
      expectBoundedCardinality(telemetry);
    });
  });

  test('a status of 400 or more passes, and marks the client span as an error', () async {
    final handled = await send('busy');
    expect(results.single.valueOrNull?.status, 503);
    expect(spans.spans.singleWhere((span) => span.kind == .client).error, isTrue);
    expect(stepOf(handled).failed, isTrue);
    expect(telemetry.metric(StandardMetrics.clientDuration, dimensions: {'status': '5xx'}), greaterThanOrEqualTo(0));
  });

  for (final (id, kind, statusClass, code) in [
    ('slow', UpstreamTimedOut, 'timeout', 'cadence.upstream_timeout'),
    ('down', UpstreamFailed, 'error', 'cadence.upstream_failed'),
    ('bug', Unexpected, 'error', 'cadence.unexpected'),
  ]) {
    test('the exception of the call "$id" gives a Fail with $kind, and the call does not throw', () async {
      final handled = await send(id);
      expect(handled.response.status, 204);
      expect(results.single.issuesOrNull!.single.kind.runtimeType, kind);
    });

    test('the exception of the call "$id" gives the status class $statusClass, and an error span', () async {
      final handled = await send(id);
      final client = spans.spans.singleWhere((span) => span.kind == .client);
      expect(StandardMetrics.statusClassOf(stepOf(handled)), statusClass);
      expect(client.error, isTrue);
      expect(client.attributes['cadence.issue_codes'], [code]);
    });
  }

  test('a method that is not standard is _OTHER in the span and the metric', () async {
    final handled = await send('odd');
    expect(stepOf(handled).method, const HttpMethod('BREW'));
    expect(spans.spans.singleWhere((span) => span.kind == .client).name, '_OTHER /rates/{currency}');
    expect(telemetry.metrics.singleWhere((metric) => metric.name == StandardMetrics.clientDuration).dimensions, {
      'method': '_OTHER',
      'service': 'rates',
      'status': '2xx',
    });
  });

  test('the step as Data has the call, and the redaction applies to its issues', () {
    final step = OutboundCall(
      const Duration(milliseconds: 3),
      'rates',
      method: HttpMethod.get,
      route: '/rates/{currency}',
      spanId: '00f067aa0ba902b7',
      took: const Duration(milliseconds: 40),
      issues: Issues.single(const UpstreamTimedOut('rates')),
    );
    expect(step.toData(), {
      'type': 'outbound',
      'at': 3000,
      'service': 'rates',
      'method': 'GET',
      'route': '/rates/{currency}',
      'spanId': '00f067aa0ba902b7',
      'took': 40000,
      'issues': const Redaction.standard().apply(step.issues),
    });
    expect(StandardMetrics.statusClassOf(step), 'timeout');
  });

  for (final (name, status, statusClass) in [
    ('no status', null, 'none'),
    ('a status out of range', 99, 'other'),
    ('the status 404', 404, '4xx'),
  ]) {
    test('the status class of a call with $name is $statusClass', () {
      final call = OutboundCall(.zero, 'rates', method: HttpMethod.get, route: '/rates', spanId: 'a', status: status);
      expect(StandardMetrics.statusClassOf(call), statusClass);
    });
  }

  test('a context with no trace recorder runs the call and records nothing', () async {
    final ctx = RequestContext(requestId: const RequestId('req_2'), endpoint: _endpoint);
    final sent = <Map<String, String>>[];
    final result = await ctx.outbound('rates', method: HttpMethod.get, route: '/rates', (headers) async {
      sent.add(headers);
      return 1;
    });
    expect(result.valueOrNull, 1);
    expect(sent.single['traceparent'], startsWith('00-${ctx.trace.traceId}-'));
  });
}
