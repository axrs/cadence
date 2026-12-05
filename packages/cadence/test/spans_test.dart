import 'dart:convert';

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:test/test.dart';

Checked<String> _readId(RequestReader r) {
  final id = r.path('productId', const TextRule(minLength: 2));
  return r.build(() => id.value);
}

const _getProduct = Endpoint<String>.get(
  '/products/:productId',
  name: 'GetProduct',
  incoming: RequestContract<String>(name: 'IncomingGetProduct', read: _readId),
  authentication: .none,
  responses: {204: ResponseSpec.empty()},
);

final class _Empty extends ActionHandler<String> {
  const _Empty();

  @override
  Future<Reply> handle(String incoming, RequestContext ctx) async => const Reply.noContent();
}

/// An export that keeps each span.
final class _Keep implements SpanExport {
  final spans = <Span>[];

  @override
  void record(Span span) => spans.add(span);
}

RawRequest _get(String path, {String? traceId, String? traceparent}) => RawRequest(
  method: HttpMethod.get,
  uri: Uri.parse(path),
  headers: traceparent == null ? const Headers.empty() : Headers.of({'traceparent': traceparent}),
  body: RequestBody.empty(),
  meta: RequestMeta(requestId: const RequestId('req_1'), source: 'test', traceId: traceId),
);

App<String, String> _app(SpanExport spans) => App.build<String, String>(
  routes: [Route<String, String>.of(_getProduct, (_) => const _Empty())],
  root: 'root',
  observability: Observability(
    logs: LogPolicy.json(write: (_) {}),
    spans: spans,
  ),
).valueOrNull!;

const _w3c = '4bf92f3577b34da6a3ce929d0e0e4736';

void main() {
  test('a request gives one server span named after the route template, with the HTTP attributes', () async {
    final keep = _Keep();
    await _app(keep).handle(_get('/products/prd_1', traceId: _w3c));
    final server = keep.spans.first;
    expect(server.name, 'GET /products/:productId');
    expect(server.kind, SpanKind.server);
    expect(server.traceId, _w3c);
    expect(server.spanId, matches(RegExp(r'^[0-9a-f]{16}$')));
    expect(server.parentSpanId, isNull);
    expect(server.error, isFalse);
    expect(server.end.isBefore(server.start), isFalse);
    expect(server.attributes, {
      'http.request.method': 'GET',
      'http.route': '/products/:productId',
      'http.response.status_code': 204,
      'cadence.request_id': 'req_1',
      'cadence.endpoint': 'GetProduct',
      'cadence.api_version': '1',
      'cadence.terminal_node': server.attributes['cadence.terminal_node']!,
      'cadence.settle': 'none',
    });
  });

  test('a method that the app does not know gives a span named _OTHER, not the method of the client', () async {
    final keep = _Keep();
    await _app(keep).handle(
      RawRequest(
        method: const HttpMethod('X42'),
        uri: Uri.parse('/products/prd_1'),
        headers: const Headers.empty(),
        body: RequestBody.empty(),
        meta: const RequestMeta(requestId: RequestId('req_1'), source: 'test'),
      ),
    );
    final server = keep.spans.first;
    expect((server.name, server.attributes['http.request.method']), (StandardMetrics.otherMethod, '_OTHER'));
  });

  test('a traceparent header puts the server span in the trace of the caller, as its child', () async {
    final keep = _Keep();
    const caller = '00f067aa0ba902b7';
    final handled = await _app(keep).handle(
      _get('/products/prd_1', traceId: 'Root=1-5759e988-bd862e3fe1be46a994272793', traceparent: '00-$_w3c-$caller-01'),
    );
    final server = keep.spans.first;
    expect((server.traceId, server.parentSpanId), (_w3c, caller));
    expect(handled.trace.span.traceId, _w3c);
    expect(handled.trace.span.traceparent, isNot(contains(caller)));
  });

  test('a traceparent header that is not correct keeps the trace id of the adapter, with no parent', () async {
    final keep = _Keep();
    await _app(keep).handle(_get('/products/prd_1', traceId: _w3c, traceparent: '00-${'0' * 32}-00f067aa0ba902b7-01'));
    final server = keep.spans.first;
    expect((server.traceId, server.parentSpanId), (_w3c, null));
  });

  test('each phase is a child span, and each node visit is an event of its phase', () async {
    final keep = _Keep();
    final handled = await _app(keep).handle(_get('/products/prd_1'));
    final [server, ...phases] = keep.spans;
    expect(phases.map((span) => span.name), contains('cadence.phase SYSTEM'));
    expect(phases.every((span) => span.parentSpanId == server.spanId && span.traceId == server.traceId), isTrue);
    expect(phases.every((span) => span.kind == .internal), isTrue);
    final events = [for (final span in phases) ...span.events.map((event) => event.name)];
    final visits = [
      for (final step in handled.trace.steps)
        if (step case NodeVisited(:final node)) node.wireName,
    ];
    expect(events.toSet(), visits.toSet());
    final system = phases.firstWhere((span) => span.name == 'cadence.phase SYSTEM');
    expect(system.events.first.attributes['cadence.answer'], isA<String>());
  });

  test('a request with no route has the method as its name, and the codes of its issues', () async {
    final keep = _Keep();
    await _app(keep).handle(_get('/orders/1'));
    final server = keep.spans.first;
    expect(server.name, 'GET');
    expect(server.attributes, isNot(contains('http.route')));
    expect(server.attributes['cadence.issue_codes'], ['cadence.not_found']);
    expect(server.attributes, isNot(contains('cadence.settle')));
  });

  test('a trace id that is not a W3C trace id gets a new one', () {
    expect(Span.traceIdOf('Root=1-abc'), matches(RegExp(r'^[0-9a-f]{32}$')));
    expect(Span.traceIdOf('0' * 32), isNot('0' * 32));
    expect(Span.traceIdOf(_w3c), _w3c);
    expect(Span.newTraceId(), isNot(Span.newTraceId()));
  });

  test('SpanExport.stdout writes one JSON object, and an export that throws does not change the response', () async {
    final lines = <String>[];
    final app = _app(SpanExport.composite([const _Throws(), SpanExport.stdout(write: lines.add)]));
    expect((await app.handle(_get('/products/prd_1', traceId: _w3c))).response.status, 204);
    final server = jsonDecode(lines.first) as Map<String, Object?>;
    expect(server['name'], 'GET /products/:productId');
    expect(server['kind'], 'server');
    expect(server['traceId'], _w3c);
    expect(server, isNot(contains('status')));
    final phase = jsonDecode(lines[1]) as Map<String, Object?>;
    expect((phase['events']! as List).first, containsPair('name', isA<String>()));
    const SpanExport.none().record(
      Span(
        name: 'x',
        kind: .internal,
        traceId: _w3c,
        spanId: '00f067aa0ba902b7',
        start: DateTime.utc(2026),
        end: DateTime.utc(2026),
      ),
    );
  });

  test('a 5xx status marks the server span as an error', () {
    final trace = DecisionTrace(
      requestId: const RequestId('req_1'),
      startedAt: DateTime.utc(2026),
      duration: const Duration(milliseconds: 1),
      status: 503,
      terminalNode: .isServiceAvailable,
      steps: const [],
    );
    final [server] = requestSpans(trace, 'GET');
    expect(server.error, isTrue);
    expect(server.toData()['status'], 'error');
    expect(server.links, isEmpty);
    expect(const SpanLink(_w3c, '00f067aa0ba902b7').toData(), {'traceId': _w3c, 'spanId': '00f067aa0ba902b7'});
  });
}

final class _Throws implements SpanExport {
  const _Throws();

  @override
  void record(Span span) => throw StateError('the collector is down');
}
