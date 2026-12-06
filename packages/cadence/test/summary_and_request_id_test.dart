import 'dart:convert' hide JsonCodec;

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:test/test.dart';

Checked<String> readId(RequestReader r) {
  final id = r.path('id', const TextRule(pattern: r'^prd_', patternName: 'product_id'));
  return r.build(() => id.value);
}

/// `prd_404` is missing, and `prd_409` is a conflict. Each other id gives `204`.
final class ProductHandler extends ActionHandler<String> {
  @override
  Future<Reply> handle(String incoming, RequestContext ctx) async => switch (incoming) {
    'prd_404' => Reply.fail(NotFound('product', id: incoming)),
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
        authentication: .none,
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
  meta: const RequestMeta(requestId: RequestId('req_adapter'), source: 'test'),
);

Map<String, Object?> decode(String line) => jsonDecode(line) as Map<String, Object?>;

/// The summary lines in [lines], without the lines of the safety net.
List<Map<String, Object?>> summaries(List<String> lines) =>
    lines.map(decode).where((line) => line['handler.threw'] == null).toList();

void main() {
  group('the summary line', () {
    test('each request gets one line at the level info, with its status and its node', () async {
      final lines = <String>[];
      await app(lines).call(request('/products/prd_1'));
      final line = summaries(lines).single;
      expect((line['level'], line['message']), ('info', '204 at to_content'));
      expect(line, isNot(contains('trace')));
    });

    test('the line has the request id, the endpoint and the template of the route', () async {
      final lines = <String>[];
      await app(lines).call(request('/products/prd_1'));
      final line = summaries(lines).single;
      expect(line, containsPair('requestId', 'req_adapter'));
      expect(line, containsPair('endpoint', 'GetProduct'));
      expect(line, containsPair('routeTemplate', '/products/:id'));
    });

    test('a request with no route also gets a line, without an endpoint', () async {
      final lines = <String>[];
      await app(lines).call(request('/orders/1'));
      final line = summaries(lines).single;
      expect((line['status'], line['terminalNode'], line['level']), (404, 'route_matched', 'warn'));
      expect(line, isNot(contains('endpoint')));
    });

    for (final (path, status, level) in [
      ('/products/prd_409', 409, 'info'),
      ('/products/prd_404', 404, 'warn'),
      ('/products/nope', 422, 'info'),
      ('/products/prd_500', 500, 'error'),
    ]) {
      test('a status of $status gives the level $level', () async {
        final lines = <String>[];
        await app(lines).call(request(path));
        final line = summaries(lines).single;
        expect((line['status'], line['level']), (status, level));
      });
    }

    test('a line of an error has the trace', () async {
      final lines = <String>[];
      await app(lines).call(request('/products/prd_500'));
      expect(summaries(lines).single['trace'], isA<Map<String, Object?>>());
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

    group('if it is true', () {
      late List<String> lines;
      late Handled handled;
      setUp(() async {
        lines = <String>[];
        handled = await app(lines, system: trusted).handle(request('/products/prd_404', requestIdHeader: 'abc-123'));
      });

      test('the id of the header goes into the response and the problem', () {
        expect(handled.response.headers.first('x-request-id'), 'abc-123');
        expect((jsonDecode(utf8.decode(handled.response.body.bytes!)) as Map)['requestId'], 'abc-123');
      });

      test('the id of the header goes into the trace and the log', () {
        expect(handled.trace.requestId, 'abc-123');
        expect(summaries(lines).single['requestId'], 'abc-123');
      });

      test('the trace keeps the id of the adapter in a note', () {
        expect(handled.trace.steps.whereType<NoteRecorded>().map((note) => (note.key, note.value)), [
          ('request_id.adapter', 'req_adapter'),
        ]);
      });
    });

    for (final (name, bad) in [
      ('a space', 'has space'),
      ('129 characters', 'a' * 129),
      ('markup', '<script>'),
      ('no characters', ''),
    ]) {
      test('an id with $name does not agree with the pattern, so the app does not use it', () async {
        final handled = await app(
          [],
          system: trusted,
          summary: false,
        ).handle(request('/products/prd_1', requestIdHeader: bad));
        expect(handled.response.headers.first('x-request-id'), 'req_adapter');
      });
    }

    for (final id in ['abc-123', '1-67891233-abcdef012345678912345678', 'Root=1-5759e988', 'a/b+c=']) {
      test('the pattern accepts the id $id', () {
        expect(SystemPolicy.requestIdPattern.hasMatch(id), isTrue);
      });
    }
  });
}
