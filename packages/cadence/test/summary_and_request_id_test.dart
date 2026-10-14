import 'dart:convert' hide JsonCodec;

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:test/test.dart';

Checked<String> readId(RequestReader r) {
  final id = r.path('id', const TextRule(pattern: r'^prd_', patternName: 'product_id'));
  return r.build(() => id());
}

/// `prd_404` is missing, and `prd_409` is a conflict. Each other id gives `204`.
final class ProductHandler extends ActionHandler<String> {
  @override
  Future<Reply> handle(String incoming, RequestContext ctx) async => switch (incoming) {
    'prd_404' => Reply.fail(NotFound('product', incoming)),
    'prd_409' => Reply.fail(const Conflict()),
    'prd_500' => throw StateError('broken'),
    _ => const Reply.noContent(),
  };
}

App<Object?, Object?> app(
  List<String> lines, {
  SystemPolicy system = const SystemPolicy(),
  bool summary = true,
  bool logBadRequests = false,
}) => App.build<Object?, Object?>(
  routes: [
    Route.of(
      const Endpoint<String>(
        name: 'GetProduct',
        method: HttpMethod.get,
        path: '/products/:id',
        incoming: RequestContract<String>(name: 'IncomingGetProduct', read: readId),
        authentication: Authentication.none,
        responses: {},
        issues: {NotFound.info, Conflict.info},
      ),
      (deps) => ProductHandler(),
    ),
  ],
  root: null,
  system: system,
  observability: Observability(
    logs: LogPolicy.json(write: lines.add, summary: summary, logBadRequests: logBadRequests),
  ),
).valueOrNull!;

RawRequest request(String path, {HttpMethod method = HttpMethod.get, String? requestIdHeader}) => RawRequest(
  method: method,
  uri: Uri.parse(path),
  headers: requestIdHeader == null ? const Headers.empty() : Headers.of({'x-request-id': requestIdHeader}),
  body: RequestBody.empty(),
  meta: const RequestMeta(requestId: 'req_adapter', source: 'test'),
);

Map<String, Object?> decode(String line) => jsonDecode(line) as Map<String, Object?>;

/// The summary lines in [lines], without the lines of the safety net.
List<Map<String, Object?>> summaries(List<String> lines) => [
  for (final line in lines.map(decode))
    if (line['handler.threw'] == null) line,
];

void main() {
  group('the summary line', () {
    test('each request gets one line, with the endpoint and the template of its route', () async {
      final lines = <String>[];
      await app(lines).call(request('/products/prd_1'));
      final line = summaries(lines).single;
      expect(line['level'], 'info');
      expect(line['message'], '204 at to_content');
      expect(line, containsPair('requestId', 'req_adapter'));
      expect(line, containsPair('endpoint', 'GetProduct'));
      expect(line, containsPair('routeTemplate', '/products/:id'));
      expect(line, isNot(contains('trace')));
    });

    test('a request with no route also gets a line, without an endpoint', () async {
      final lines = <String>[];
      await app(lines).call(request('/orders/1'));
      final line = summaries(lines).single;
      expect((line['status'], line['terminalNode'], line['level']), (404, 'route_matched', 'warn'));
      expect(line, isNot(contains('endpoint')));
    });

    test('the level depends on the status', () async {
      final lines = <String>[];
      final built = app(lines);
      for (final path in ['/products/prd_409', '/products/prd_404', '/products/nope', '/products/prd_500']) {
        await built.call(request(path));
      }
      expect(
        [for (final line in summaries(lines)) (line['status'], line['level'])],
        [
          (409, 'info'),
          (404, 'warn'),
          (422, 'info'),
          (500, 'error'),
        ],
      );
      expect(summaries(lines).last['trace'], isA<Map<String, Object?>>());
    });

    test('with logBadRequests, a 422 is a warning', () async {
      final lines = <String>[];
      await app(lines, logBadRequests: true).call(request('/products/nope'));
      expect(summaries(lines).single['level'], 'warn');
    });

    test('with summary false, the app writes no summary line', () async {
      final lines = <String>[];
      await app(lines, summary: false).call(request('/products/prd_1'));
      expect(lines, isEmpty);
    });
  });

  group('trustRequestIdHeader', () {
    const trusted = SystemPolicy(trustRequestIdHeader: true);

    test('by default, the app keeps the id of the adapter', () async {
      final handled = await app([], summary: false).handle(request('/products/prd_1', requestIdHeader: 'abc-123'));
      expect(handled.response.headers.first('x-request-id'), 'req_adapter');
      expect(handled.trace.requestId, 'req_adapter');
    });

    test('if it is true, the id of the header goes into the response, the problem, the trace and the log', () async {
      final lines = <String>[];
      final handled = await app(
        lines,
        system: trusted,
      ).handle(request('/products/prd_404', requestIdHeader: 'abc-123'));
      expect(handled.response.headers.first('x-request-id'), 'abc-123');
      expect((jsonDecode(utf8.decode(handled.response.body.bytes!)) as Map)['requestId'], 'abc-123');
      expect(handled.trace.requestId, 'abc-123');
      expect(summaries(lines).single['requestId'], 'abc-123');
      expect(
        handled.trace.steps.whereType<NoteRecorded>().map((note) => (note.key, note.value)),
        [('request_id.adapter', 'req_adapter')],
      );
    });

    test('an id that does not agree with the pattern is not used', () async {
      final built = app([], system: trusted, summary: false);
      for (final bad in ['has space', 'a' * 129, '<script>', '']) {
        final handled = await built.handle(request('/products/prd_1', requestIdHeader: bad));
        expect(handled.response.headers.first('x-request-id'), 'req_adapter', reason: bad);
      }
    });

    test('the pattern accepts the usual forms of an id', () {
      for (final id in [
        'abc-123',
        '1-67891233-abcdef012345678912345678',
        'Root=1-5759e988;'.replaceAll(';', ''),
        'a/b+c=',
      ]) {
        expect(SystemPolicy.requestIdPattern.hasMatch(id), isTrue, reason: id);
      }
    });
  });
}
