import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_otel/cadence_otel.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:test/test.dart';

const _traceId = '4bf92f3577b34da6a3ce929d0e0e4736';
final _start = DateTime.utc(2026, 12, 8, 10);

Span _span(String name, {bool error = false}) => Span(
  name: name,
  kind: .server,
  traceId: _traceId,
  spanId: '00f067aa0ba902b7',
  start: _start,
  end: _start.add(const Duration(milliseconds: 3)),
  error: error,
);

/// One request that a sender got.
typedef _Sent = ({Uri url, Map<String, String> headers, Map<String, Object?> body});

/// A sender that keeps each request and answers with [status].
final class _Collector {
  _Collector([this.status = 200]);

  int status;
  final sent = <_Sent>[];

  Future<int> send(Uri url, Map<String, String> headers, List<int> body) async {
    sent.add((url: url, headers: headers, body: jsonDecode(utf8.decode(body)) as Map<String, Object?>));
    return status;
  }

  /// The names of the spans in each request.
  List<List<String>> get names => [for (final request in sent) _names(request.body)];
}

List<Map<String, Object?>> _spans(Map<String, Object?> body) {
  final resource = (body['resourceSpans']! as List).single as Map<String, Object?>;
  final scope = (resource['scopeSpans']! as List).single as Map<String, Object?>;
  return [for (final span in scope['spans']! as List) span as Map<String, Object?>];
}

List<String> _names(Map<String, Object?> body) => [for (final span in _spans(body)) span['name']! as String];

/// An event that goes through the outbox.
final class Indexed {
  const Indexed(this.key);
  final String key;

  static const contract = Contract<Indexed>(name: 'Indexed', schema: ObjectRule(_read), toData: _toData);

  static Checked<Indexed> _read(ObjectReader f) {
    final key = f.required('key', const TextRule(minLength: 1));
    return f.build(() => Indexed(key.value));
  }

  static Object? _toData(Indexed e) => {'key': e.key};
}

Checked<String> _readId(RequestReader r) {
  final id = r.path('id', const TextRule());
  return r.build(() => id.value);
}

/// Records one outbox effect.
final class _Index extends ActionHandler<String> {
  @override
  Future<Reply> handle(String incoming, RequestContext ctx) async {
    ctx.effects.record(Indexed(incoming));
    return const Reply.noContent();
  }
}

final _route = Route<String, String>.of(
  const Endpoint<String>(
    name: 'Index',
    method: HttpMethod.post,
    path: '/index/:id',
    incoming: RequestContract<String>(name: 'IncomingIndex', read: _readId),
    authentication: .none,
    idempotency: Idempotency.notApplicable(reason: 'a test'),
    responses: {204: ResponseSpec.empty()},
  ),
  (_) => _Index(),
);

/// A span with a parent, attributes of each type, an event, a link and an error.
final _fullSpan = Span(
  name: 'cadence.effect.deliver Indexed',
  kind: .producer,
  traceId: _traceId,
  spanId: '00f067aa0ba902b7',
  parentSpanId: '1111111111111111',
  start: _start,
  end: _start.add(const Duration(microseconds: 1500)),
  attributes: {
    'http.response.status_code': 204,
    'cadence.endpoint': 'Index',
    'cadence.ok': true,
    'cadence.ratio': 0.5,
    'cadence.issue_codes': ['cadence.not_found'],
  },
  events: [
    SpanEvent('is_forbidden', _start, attributes: const {'cadence.answer': 'no'}),
  ],
  links: const [SpanLink(_traceId, '2222222222222222')],
  error: true,
);

/// The OTLP/JSON of [_fullSpan], with its [start] in nanoseconds.
Map<String, Object?> _fullSpanData(String start) => {
  'traceId': _traceId,
  'spanId': '00f067aa0ba902b7',
  'parentSpanId': '1111111111111111',
  'name': 'cadence.effect.deliver Indexed',
  'kind': 4,
  'startTimeUnixNano': start,
  'endTimeUnixNano': '${_start.microsecondsSinceEpoch + 1500}000',
  'attributes': [
    {
      'key': 'http.response.status_code',
      'value': {'intValue': '204'},
    },
    {
      'key': 'cadence.endpoint',
      'value': {'stringValue': 'Index'},
    },
    {
      'key': 'cadence.ok',
      'value': {'boolValue': true},
    },
    {
      'key': 'cadence.ratio',
      'value': {'doubleValue': 0.5},
    },
    {
      'key': 'cadence.issue_codes',
      'value': {
        'arrayValue': {
          'values': [
            {'stringValue': 'cadence.not_found'},
          ],
        },
      },
    },
  ],
  'events': [
    {
      'timeUnixNano': start,
      'name': 'is_forbidden',
      'attributes': [
        {
          'key': 'cadence.answer',
          'value': {'stringValue': 'no'},
        },
      ],
    },
  ],
  'links': [
    {'traceId': _traceId, 'spanId': '2222222222222222'},
  ],
  'status': {'code': 2},
};

void main() {
  group('otlpTraces', () {
    group('of a span with every field', () {
      late Map<String, Object?> body;
      late Map<String, Object?> resource;
      setUp(() {
        body = otlpTraces([_fullSpan], serviceName: 'shop', resource: const {'deployment.environment': 'test'});
        resource = (body['resourceSpans']! as List).single as Map<String, Object?>;
      });

      test('gives one resource with the service name and the attributes of the resource', () {
        expect(resource['resource'], {
          'attributes': [
            {
              'key': 'service.name',
              'value': {'stringValue': 'shop'},
            },
            {
              'key': 'deployment.environment',
              'value': {'stringValue': 'test'},
            },
          ],
        });
      });

      test('gives one scope', () {
        expect(((resource['scopeSpans']! as List).single as Map)['scope'], {'name': 'cadence'});
      });

      test('gives the span in OTLP/JSON', () {
        expect(_spans(body).single, _fullSpanData('${_start.microsecondsSinceEpoch}000'));
      });
    });

    test('a span with no parent, attributes, events, links or error has only the required fields', () {
      final span = _spans(otlpTraces([_span('GET')])).single;
      expect(span.keys, ['traceId', 'spanId', 'name', 'kind', 'startTimeUnixNano', 'endTimeUnixNano']);
      expect(span['kind'], 2);
    });
  });

  group('OtlpSpanExport', () {
    for (final (base, traces) in [
      ('http://localhost:4318', 'http://localhost:4318/v1/traces'),
      ('https://otel.example/base/', 'https://otel.example/base/v1/traces'),
      ('http://localhost:4318/v1/traces', 'http://localhost:4318/v1/traces'),
    ]) {
      test('the URL of the traces of $base gets /v1/traces once', () {
        expect(OtlpSpanExport.tracesUri(Uri.parse(base)), Uri.parse(traces));
      });
    }

    group('with a batch of 2 and three spans', () {
      late _Collector collector;
      late OtlpSpanExport export;
      late Checked<void> flushed;
      setUp(() async {
        collector = _Collector();
        export =
            OtlpSpanExport(
                Uri.parse('http://localhost:4318'),
                batch: 2,
                headers: const {'x-api-key': 'k'},
                send: collector.send,
              )
              ..record(_span('a'))
              ..record(_span('b'))
              ..record(_span('c'));
        flushed = await export.flush();
      });

      test('sends a batch when the queue is full, and flush sends the rest', () {
        expect(flushed.isPass, isTrue);
        expect(collector.names, [
          ['a', 'b'],
          ['c'],
        ]);
        expect((export.pending, export.dropped), (0, 0));
      });

      test('sends to the URL of the traces, with the headers', () {
        expect(collector.sent.first.url, Uri.parse('http://localhost:4318/v1/traces'));
        expect(collector.sent.first.headers, {'x-api-key': 'k', 'content-type': 'application/json'});
      });

      test('a flush of an empty queue sends nothing', () async {
        expect((await export.flush()).isPass, isTrue);
        expect(collector.sent, hasLength(2));
      });
    });

    test('a status that is not 2xx drops the batch, and flush gives UpstreamFailed', () async {
      final collector = _Collector(503);
      final export = OtlpSpanExport(Uri.parse('http://localhost:4318'), send: collector.send)..record(_span('a'));
      final result = await export.flush();
      final issue = result.issuesOrNull!.single;
      expect(issue.kind, isA<UpstreamFailed>());
      expect((issue.kind as UpstreamFailed).upstreamStatus, 503);
      expect((export.pending, export.dropped), (0, 1));
    });

    test('a sender that throws gives Fail, and does not throw', () async {
      final throws = OtlpSpanExport(
        Uri.parse('http://localhost:4318'),
        send: (_, _, _) async => throw const SocketException('refused'),
      )..record(_span('a'));
      expect((await throws.flush()).issuesOrNull!.single.kind, isA<UpstreamFailed>());
    });

    test('a sender that is too slow gives Fail, and drops the batch', () async {
      final slow = OtlpSpanExport(
        Uri.parse('http://localhost:4318'),
        timeout: const Duration(milliseconds: 10),
        send: (_, _, _) => Completer<int>().future,
      )..record(_span('a'));
      expect((await slow.flush()).issuesOrNull!.single.kind, isA<UpstreamTimedOut>());
      expect(slow.dropped, 1);
    });

    test('a full queue drops the next span', () async {
      final collector = _Collector();
      final export = OtlpSpanExport(Uri.parse('http://localhost:4318'), batch: 10, maxQueue: 2, send: collector.send)
        ..record(_span('a'))
        ..record(_span('b'))
        ..record(_span('c'));
      expect((export.pending, export.dropped), (2, 1));
      await export.flush();
      expect(collector.names, [
        ['a', 'b'],
      ]);
    });

    test('a collector shows a request and the delivery of its effect, linked', () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final received = <({String path, String? type, Map<String, Object?> body})>[];
      // The test server answers each request on its own. The stream does not wait for the answer.
      // ignore: avoid-passing-async-when-sync-expected
      final listening = server.listen((request) async {
        final body = jsonDecode(await utf8.decodeStream(request)) as Map<String, Object?>;
        received.add((path: request.uri.path, type: request.headers.contentType?.mimeType, body: body));
        request.response.statusCode = 200;
        await request.response.close();
      });
      addTearDown(() async {
        await listening.cancel();
        await server.close(force: true);
      });

      final export = OtlpSpanExport(Uri.parse('http://127.0.0.1:${server.port}'), serviceName: 'shop');
      final outbox = FakeOutboxStore();
      final app = App.build<String, String>(
        routes: [_route],
        root: 'deps',
        work: FakeUnitOfWork<String>(),
        effects: EffectHandling(
          registry: EffectRegistry<String>([
            EffectRoute.outbox<Indexed, String>(Indexed.contract, handle: (e, ctx, _) async => Checked.ok),
          ]),
          outbox: (_) => outbox,
        ),
        observability: Observability(
          logs: LogPolicy.json(write: (_) {}),
          spans: export,
        ),
      ).valueOrNull!;
      final handled = await app.handle(MkRequest.post('/index/a').toRaw().valueOrNull!);
      expect(handled.response.status, 204);
      final relay = OutboxRelay.of(app).valueOrNull!;
      expect((await relay.runOnce()).valueOrNull!.delivered, 1);
      expect((await export.flush()).isPass, isTrue);

      expect(received.map((request) => (request.path, request.type)).toSet(), {('/v1/traces', 'application/json')});
      final spans = received.expand((request) => _spans(request.body)).toList();
      final server0 = spans.firstWhere((span) => span['kind'] == 2);
      final delivery = spans.firstWhere((span) => span['kind'] == 4);
      expect(server0['name'], 'POST /index/:id');
      expect(delivery['name'], 'cadence.effect.deliver Indexed');
      expect(delivery['links'], [
        {'traceId': server0['traceId'], 'spanId': server0['spanId']},
      ]);
      expect(server0['spanId'], handled.trace.span.spanId);
    });
  });
}
